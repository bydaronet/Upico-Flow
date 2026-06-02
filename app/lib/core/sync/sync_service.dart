import 'dart:typed_data';

import 'package:cross_file/cross_file.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http_parser/http_parser.dart';
import 'package:path/path.dart' as p;

import '../../features/jornada/data/jornada_dao.dart';
import '../../features/tickets/data/local/media_dao.dart';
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

final mediaDaoProvider = Provider<MediaDao>((ref) {
  return MediaDao(ref.watch(appDatabaseProvider).db);
});

final jornadaDaoSyncProvider = Provider<JornadaDao>((ref) {
  return JornadaDao(ref.watch(appDatabaseProvider).db);
});

final syncServiceProvider = Provider<SyncService>((ref) {
  return SyncService(
    dio: ref.watch(dioProvider),
    outbox: ref.watch(outboxDaoProvider),
    tickets: ref.watch(ticketsDaoProvider),
    media: ref.watch(mediaDaoProvider),
    jornada: ref.watch(jornadaDaoSyncProvider),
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
    required MediaDao media,
    required JornadaDao jornada,
  })  : _dio = dio,
        _outbox = outbox,
        _tickets = tickets,
        _media = media,
        _jornada = jornada;

  final Dio _dio;
  final OutboxDao _outbox;
  final TicketsDao _tickets;
  final MediaDao _media;
  final JornadaDao _jornada;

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
          // A definitive rejection (4xx): this item will never succeed. Mark it
          // dead AND clear the optimistic local row's pending flag so its "sin
          // enviar" badge doesn't hang forever out of sync with the queue.
          await _outbox.markDead(item.id, _describe(e));
          await _clearOptimisticRow(item);
          failed++;
          if (item.ticketId != null) touchedTickets.add(item.ticketId!);
        }
      }
    } finally {
      _running = false;
    }

    // Clear a ticket's pending flag once ITS OWN queue is drained (not the whole
    // outbox — another ticket's pending photo must not keep this one flagged).
    for (final id in touchedTickets) {
      if (await _outbox.pendingCountForTicket(id) == 0) {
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
        await _dispatchPhoto(item);
        return;
      case OutboxKind.ticketMaterial:
        final resp = await _dio.post<Map<String, dynamic>>(
          '/tickets/${item.ticketId}/materials',
          data: item.payload,
          options: _idem(item),
        );
        await _media.confirmMaterial(item.id, resp.data?['id'] as String?);
        return;
      case OutboxKind.geoPing:
        await _dio.post<Map<String, dynamic>>(
          '/jornada/${item.payload['jornadaId']}/locations',
          data: <String, dynamic>{'pings': item.payload['pings']},
          options: _idem(item),
        );
        await _jornada.confirmGeoPings(item.id);
        return;
      case OutboxKind.jornadaOpen:
      case OutboxKind.jornadaClose:
        // Open/close are online direct calls, not queued — never enqueued.
        await _dispatchExtended(item);
        return;
      case OutboxKind.unknown:
        // Unknown kind: drop it dead rather than loop forever.
        throw _definitive('unknown outbox kind');
    }
  }

  /// Clears the pending flag on the local row a dead outbox item created, so its
  /// "sin enviar" badge doesn't linger after the item left the queue.
  Future<void> _clearOptimisticRow(OutboxItem item) async {
    switch (item.kind) {
      case OutboxKind.ticketComment:
        await _tickets.confirmComment(item.id, null);
      case OutboxKind.ticketPhoto:
        await _media.confirmPhoto(item.id);
      case OutboxKind.ticketMaterial:
        await _media.confirmMaterial(item.id, null);
      case OutboxKind.geoPing:
        await _jornada.confirmGeoPings(item.id);
      case OutboxKind.ticketPatch:
      case OutboxKind.jornadaOpen:
      case OutboxKind.jornadaClose:
      case OutboxKind.unknown:
        break;
    }
  }

  Options _idem(OutboxItem item) => Options(
        headers: <String, dynamic>{'Idempotency-Key': item.idempotencyKey},
      );

  /// Uploads a queued photo as multipart/form-data. Reading the bytes via XFile
  /// works on every platform (a real file on mobile, a blob URL on web); an
  /// unreadable source is a definitive failure → marked dead, not retried.
  Future<void> _dispatchPhoto(OutboxItem item) async {
    final localPath = item.payload['localPath'] as String?;
    if (localPath == null) {
      throw _definitive('photo path missing');
    }
    final Uint8List bytes;
    try {
      bytes = await XFile(localPath).readAsBytes();
    } catch (_) {
      throw _definitive('photo file unreadable');
    }
    final form = FormData.fromMap(<String, dynamic>{
      'kind': item.payload['kind'] ?? 'general',
      if (item.payload['caption'] != null) 'caption': item.payload['caption'],
      'file': MultipartFile.fromBytes(
        bytes,
        filename: _photoFilename(localPath),
        contentType: _mediaTypeFor(localPath),
      ),
    });
    final resp = await _dio.post<Map<String, dynamic>>(
      '/tickets/${item.ticketId}/photos',
      data: form,
      options: _idem(item),
    );
    await _media.confirmPhoto(
      item.id,
      serverId: resp.data?['id'] as String?,
      url: resp.data?['url'] as String?,
    );
  }

  /// Handlers for Sprint 3 kinds live here so the core switch stays readable.
  Future<void> _dispatchExtended(OutboxItem item) async {
    throw _definitive('handler not registered for ${item.kind.wire}');
  }

  /// A definitive (non-retryable) failure, modelled as a 400 so [drain] marks
  /// the item dead instead of retrying forever.
  DioException _definitive(String message) => DioException(
        requestOptions: RequestOptions(path: '/'),
        response: Response(requestOptions: RequestOptions(path: '/'), statusCode: 400),
        message: message,
      );

  /// A sensible upload filename: the basename when it has an image extension
  /// (mobile file path), else a default (web blob URLs carry no extension).
  String _photoFilename(String path) {
    final ext = p.extension(path).toLowerCase();
    const known = ['.jpg', '.jpeg', '.png', '.webp', '.heic'];
    return known.contains(ext) ? p.basename(path) : 'photo.jpg';
  }

  MediaType _mediaTypeFor(String path) {
    switch (p.extension(path).toLowerCase()) {
      case '.png':
        return MediaType('image', 'png');
      case '.webp':
        return MediaType('image', 'webp');
      case '.heic':
        return MediaType('image', 'heic');
      default:
        return MediaType('image', 'jpeg');
    }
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
