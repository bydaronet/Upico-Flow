import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/network/dio_client.dart';
import '../../../core/sync/outbox_dao.dart';
import '../../../core/sync/outbox_item.dart';
import '../../../core/sync/sync_service.dart';
import '../domain/ticket.dart';
import '../domain/ticket_comment.dart';
import 'local/tickets_dao.dart';

/// Raised on a known, user-presentable tickets failure.
class TicketsException implements Exception {
  const TicketsException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'TicketsException($code): $message';
}

final ticketsRepositoryProvider = Provider<TicketsRepository>((ref) {
  return TicketsRepository(
    dio: ref.watch(dioProvider),
    dao: ref.watch(ticketsDaoProvider),
    outbox: ref.watch(outboxDaoProvider),
  );
});

/// Optional list filters that map 1:1 to the BFF `GET /v1/tickets` query params.
class TicketFilters {
  const TicketFilters({
    this.status,
    this.category,
    this.priority,
    this.customerId,
    this.search,
    this.page,
    this.limit,
  });

  final String? status;
  final String? category;
  final String? priority;
  final String? customerId;
  final String? search;
  final int? page;
  final int? limit;

  Map<String, dynamic> toQuery() {
    final query = <String, dynamic>{};
    if (status != null) query['status'] = status;
    if (category != null) query['category'] = category;
    if (priority != null) query['priority'] = priority;
    if (customerId != null) query['customerId'] = customerId;
    if (search != null && search!.isNotEmpty) query['search'] = search;
    if (page != null) query['page'] = page;
    if (limit != null) query['limit'] = limit;
    return query;
  }
}

/// A ticket plus its comment thread — what the detail screen renders.
class TicketDetail {
  const TicketDetail({required this.ticket, required this.comments});
  final Ticket ticket;
  final List<TicketComment> comments;
}

/// Offline-first tickets repository. Reads come from the local SQLite cache;
/// the network only refreshes that cache. Mutations are written optimistically
/// to the cache and queued in the outbox (never sent inline), so the technician
/// keeps working with no signal and the sync worker reconciles later.
class TicketsRepository {
  TicketsRepository({
    required Dio dio,
    required TicketsDao dao,
    required OutboxDao outbox,
  })  : _dio = dio,
        _dao = dao,
        _outbox = outbox;

  final Dio _dio;
  final TicketsDao _dao;
  final OutboxDao _outbox;
  static const _uuid = Uuid();

  // --- Reads (local-first) ---

  Future<List<Ticket>> cachedTickets() => _dao.allTickets();

  Future<Ticket?> cachedTicket(String id) => _dao.getTicket(id);

  Future<List<TicketComment>> cachedComments(String id) => _dao.commentsFor(id);

  /// Fetches the list from the BFF and refreshes the cache. Returns the fresh
  /// list. Throws [TicketsException] on a hard failure (the caller can fall back
  /// to the cache).
  Future<List<Ticket>> refreshTickets({TicketFilters? filters}) async {
    try {
      final resp = await _dio.get<Map<String, dynamic>>(
        '/tickets',
        queryParameters: filters?.toQuery(),
      );
      final status = resp.statusCode ?? 0;
      if (status != 200 || resp.data == null) {
        throw _mapError(status, resp.data);
      }
      final items = resp.data!['items'];
      final tickets = (items is List)
          ? items
              .whereType<Map<String, dynamic>>()
              .map(Ticket.fromJson)
              .toList(growable: false)
          : const <Ticket>[];
      await _dao.upsertList(tickets);
      return _dao.allTickets();
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

  /// Fetches one ticket's full detail (incl. comments) and refreshes the cache.
  Future<TicketDetail> refreshDetail(String id) async {
    try {
      final resp = await _dio.get<Map<String, dynamic>>('/tickets/$id');
      final status = resp.statusCode ?? 0;
      if (status != 200 || resp.data == null) {
        throw _mapError(status, resp.data);
      }
      final data = resp.data!;
      final ticket = Ticket.fromJson(data);
      final rawComments = data['comments'];
      final comments = (rawComments is List)
          ? rawComments
              .whereType<Map<String, dynamic>>()
              .map(TicketComment.fromJson)
              .toList(growable: false)
          : const <TicketComment>[];
      await _dao.upsertDetail(ticket);
      await _dao.replaceSyncedComments(id, comments);
      return TicketDetail(ticket: ticket, comments: await _dao.commentsFor(id));
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

  // --- Mutations (optimistic + outbox) ---

  /// Changes the ticket status. Applies the change locally at once and queues a
  /// PATCH for the worker. Works fully offline.
  Future<void> changeStatus(String id, TicketStatus status) async {
    await _dao.applyOptimistic(id, {'status': status.wire});
    await _outbox.enqueue(OutboxItem(
      id: _uuid.v4(),
      ticketId: id,
      kind: OutboxKind.ticketPatch,
      payload: {'status': status.wire},
      idempotencyKey: _uuid.v4(),
      createdAt: DateTime.now(),
    ));
  }

  /// Adds a comment. Inserts an optimistic local copy (shown immediately with a
  /// "sin enviar" badge) and queues the POST.
  Future<void> addComment(String id, {required String body, required bool isInternal}) async {
    final outboxId = _uuid.v4();
    await _dao.insertPendingComment(
      ticketId: id,
      body: body,
      isInternal: isInternal,
      outboxId: outboxId,
    );
    await _dao.applyOptimistic(id, const {});
    await _outbox.enqueue(OutboxItem(
      id: outboxId,
      ticketId: id,
      kind: OutboxKind.ticketComment,
      payload: {'body': body, 'isInternal': isInternal},
      idempotencyKey: outboxId,
      createdAt: DateTime.now(),
    ));
  }

  // --- Error mapping ---

  TicketsException _mapDioException(DioException e) {
    final resp = e.response;
    if (resp != null) {
      return _mapError(resp.statusCode ?? 0, resp.data);
    }
    return const TicketsException(
      'network_error',
      'Sin conexión. Trabajás offline; se sincroniza al volver la señal.',
    );
  }

  TicketsException _mapError(int status, Object? data) {
    if (data is Map<String, dynamic>) {
      final error = data['error'];
      if (error is Map<String, dynamic>) {
        final code = (error['code'] as String?) ?? 'unknown';
        final message = (error['message'] as String?) ?? _defaultMessage(status);
        return TicketsException(code, message);
      }
    }
    return TicketsException(_codeForStatus(status), _defaultMessage(status));
  }

  String _codeForStatus(int status) {
    switch (status) {
      case 401:
        return 'unauthorized';
      case 404:
        return 'not_found';
      case 502:
        return 'upstream_unavailable';
      default:
        return 'unknown';
    }
  }

  String _defaultMessage(int status) {
    switch (status) {
      case 401:
        return 'Tu sesión expiró. Iniciá sesión de nuevo.';
      case 404:
        return 'La OT no existe o no está asignada a vos.';
      case 502:
        return 'El sistema UPICO no está disponible. Probá de nuevo.';
      default:
        return 'No se pudieron cargar las OTs.';
    }
  }
}
