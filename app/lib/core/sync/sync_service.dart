import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/tickets/data/local/tickets_dao.dart';
import '../database/database_provider.dart';
import '../network/dio_client.dart';
import 'outbox_dao.dart';
import 'outbox_item.dart';

final outboxDaoProvider = Provider<OutboxDao>((ref) {
  return OutboxDao(ref.watch(appDatabaseProvider).db);
});

final ticketsDaoProvider = Provider<TicketsDao>((ref) {
  return TicketsDao(ref.watch(appDatabaseProvider).db);
});

final syncServiceProvider = Provider<SyncService>((ref) {
  return SyncService(
    dio: ref.watch(dioProvider),
    outbox: ref.watch(outboxDaoProvider),
    tickets: ref.watch(ticketsDaoProvider),
  );
});

/// Result of one drain pass, surfaced to the UI/controller.
class SyncResult {
  const SyncResult({this.synced = 0, this.failed = 0, this.stoppedOffline = false});
  final int synced;
  final int failed;
  final bool stoppedOffline;
}

/// Drains the outbox to the BFF. The worker is intentionally simple and
/// idempotent-safe: it processes items FIFO, stamps each call with the item's
/// `Idempotency-Key`, and on the first network failure it STOPS the pass
/// (leaving the rest pending) so order is preserved and we don't hammer a dead
/// link. Transient failures bump the attempt counter; a definitive 4xx marks
/// the item dead so it stops blocking the queue.
class SyncService {
  SyncService({
    required Dio dio,
    required OutboxDao outbox,
    required TicketsDao tickets,
  })  : _dio = dio,
        _outbox = outbox,
        _tickets = tickets;

  final Dio _dio;
  final OutboxDao _outbox;
  final TicketsDao _tickets;

  bool _running = false;

  /// Drains all pending items. Re-entrancy guarded so overlapping triggers
  /// (connectivity + manual refresh) don't double-send.
  Future<SyncResult> drain() async {
    if (_running) return const SyncResult();
    _running = true;
    var synced = 0;
    var failed = 0;
    var stoppedOffline = false;
    final touchedTickets = <String>{};
    try {
      final items = await _outbox.pending();
      for (final item in items) {
        try {
          await _dispatch(item);
          await _outbox.markDone(item.id);
          synced++;
          if (item.ticketId != null) touchedTickets.add(item.ticketId!);
        } on DioException catch (e) {
          if (_isTransient(e)) {
            // Network down / server unreachable: stop here, retry next pass.
            await _outbox.recordFailure(item.id, item.attempts, e.message ?? 'network');
            stoppedOffline = true;
            failed++;
            break;
          }
          // A definitive rejection (4xx): this item will never succeed.
          await _outbox.markDead(item.id, _describe(e));
          failed++;
          if (item.ticketId != null) touchedTickets.add(item.ticketId!);
        }
      }
    } finally {
      _running = false;
    }

    // Clear the per-ticket pending flag once its queue is fully drained.
    for (final id in touchedTickets) {
      final remaining = await _outbox.pendingCount();
      if (remaining == 0) {
        await _tickets.clearPending(id);
      }
    }
    return SyncResult(synced: synced, failed: failed, stoppedOffline: stoppedOffline);
  }

  Future<void> _dispatch(OutboxItem item) async {
    switch (item.kind) {
      case OutboxKind.ticketPatch:
        await _dio.patch<dynamic>(
          '/tickets/${item.ticketId}',
          data: item.payload,
          options: _idem(item),
        );
        return;
      case OutboxKind.ticketComment:
        final resp = await _dio.post<Map<String, dynamic>>(
          '/tickets/${item.ticketId}/comments',
          data: item.payload,
          options: _idem(item),
        );
        await _tickets.confirmComment(item.id, resp.data?['id'] as String?);
        return;
      case OutboxKind.ticketPhoto:
      case OutboxKind.ticketMaterial:
      case OutboxKind.jornadaOpen:
      case OutboxKind.jornadaClose:
      case OutboxKind.geoPing:
        // Wired up in their respective sprints' handlers.
        await _dispatchExtended(item);
        return;
      case OutboxKind.unknown:
        // Unknown kind: drop it dead rather than loop forever.
        throw DioException(
          requestOptions: RequestOptions(path: '/'),
          response: Response(requestOptions: RequestOptions(path: '/'), statusCode: 400),
          message: 'unknown outbox kind',
        );
    }
  }

  Options _idem(OutboxItem item) => Options(
        headers: <String, dynamic>{'Idempotency-Key': item.idempotencyKey},
      );

  /// Handlers for Sprint 2/3 kinds live here so the core switch stays readable.
  /// Extended by [SyncServiceExtensions] in their feature modules.
  Future<void> _dispatchExtended(OutboxItem item) async {
    throw DioException(
      requestOptions: RequestOptions(path: '/'),
      response: Response(requestOptions: RequestOptions(path: '/'), statusCode: 400),
      message: 'handler not registered for ${item.kind.wire}',
    );
  }

  bool _isTransient(DioException e) {
    final code = e.response?.statusCode;
    if (code == null) return true; // no response => network/timeout
    return code >= 500; // 5xx: retry. 4xx: definitive.
  }

  String _describe(DioException e) {
    final data = e.response?.data;
    if (data is Map && data['error'] is Map) {
      return (data['error']['message'] as String?) ?? 'rejected';
    }
    return 'HTTP ${e.response?.statusCode}';
  }
}
