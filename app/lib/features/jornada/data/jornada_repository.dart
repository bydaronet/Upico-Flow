import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/database_provider.dart';
import '../../../core/network/dio_client.dart';
import '../../../core/sync/outbox_dao.dart';
import '../../../core/sync/outbox_item.dart';
import '../../../core/sync/sync_service.dart';
import '../domain/jornada.dart';
import 'jornada_dao.dart';

/// Raised on a known, user-presentable jornada failure.
class JornadaException implements Exception {
  const JornadaException(this.code, this.message);
  final String code;
  final String message;
  @override
  String toString() => 'JornadaException($code): $message';
}

final jornadaDaoProvider = Provider<JornadaDao>((ref) {
  return JornadaDao(ref.watch(appDatabaseProvider).db);
});

final jornadaRepositoryProvider = Provider<JornadaRepository>((ref) {
  return JornadaRepository(
    dio: ref.watch(dioProvider),
    dao: ref.watch(jornadaDaoProvider),
    outbox: ref.watch(outboxDaoProvider),
  );
});

/// Talks to the BFF jornada endpoints. Open/close are ONLINE actions (a shift is
/// a deliberate start/stop, normally done with signal); geo pings, by contrast,
/// are queued in the outbox so tracking survives a signal drop in the field.
class JornadaRepository {
  JornadaRepository({
    required Dio dio,
    required JornadaDao dao,
    required OutboxDao outbox,
  })  : _dio = dio,
        _dao = dao,
        _outbox = outbox;

  final Dio _dio;
  final JornadaDao _dao;
  final OutboxDao _outbox;
  static const _uuid = Uuid();

  Future<Jornada?> localCurrent() => _dao.currentOpen();

  /// GET /v1/jornada/current → refreshes the local copy.
  Future<Jornada?> fetchCurrent() async {
    try {
      final resp = await _dio.get<Map<String, dynamic>>('/jornada/current');
      final data = resp.data?['jornada'];
      if (data is Map<String, dynamic>) {
        final j = Jornada.fromJson(data);
        await _dao.save(j);
        return j;
      }
      return null;
    } on DioException catch (e) {
      throw _map(e);
    }
  }

  /// POST /v1/jornada/open — consent is mandatory.
  Future<Jornada> open({required bool consent}) async {
    try {
      final resp = await _dio.post<Map<String, dynamic>>(
        '/jornada/open',
        data: <String, dynamic>{'consent': consent},
        options: Options(headers: {'Idempotency-Key': _uuid.v4()}),
      );
      final j = Jornada.fromJson(resp.data ?? const <String, dynamic>{});
      await _dao.save(j);
      return j;
    } on DioException catch (e) {
      throw _map(e);
    }
  }

  /// POST /v1/jornada/{id}/close.
  Future<Jornada> close(String id) async {
    try {
      final resp = await _dio.post<Map<String, dynamic>>(
        '/jornada/$id/close',
        options: Options(headers: {'Idempotency-Key': _uuid.v4()}),
      );
      final j = Jornada.fromJson(resp.data ?? const <String, dynamic>{});
      await _dao.markClosed(id, j.endedAt ?? DateTime.now());
      return j;
    } on DioException catch (e) {
      throw _map(e);
    }
  }

  /// Queues a geo ping for the open jornada (offline-safe). The sync worker
  /// posts it to /v1/jornada/{id}/locations.
  Future<void> enqueueGeoPing({
    required String jornadaId,
    required double lat,
    required double lng,
    double? accuracy,
    required DateTime capturedAt,
  }) async {
    final outboxId = _uuid.v4();
    await _dao.insertGeoPing(
      jornadaId: jornadaId,
      lat: lat,
      lng: lng,
      accuracy: accuracy,
      capturedAt: capturedAt,
      outboxId: outboxId,
    );
    await _outbox.enqueue(OutboxItem(
      id: outboxId,
      ticketId: null,
      kind: OutboxKind.geoPing,
      payload: <String, dynamic>{
        'jornadaId': jornadaId,
        'pings': <Map<String, dynamic>>[
          <String, dynamic>{
            'lat': lat,
            'lng': lng,
            if (accuracy != null) 'accuracy': accuracy,
            'capturedAt': capturedAt.toUtc().toIso8601String(),
          },
        ],
      },
      idempotencyKey: outboxId,
      createdAt: DateTime.now(),
    ));
  }

  Future<int> pendingPingCount(String jornadaId) => _dao.pendingPingCount(jornadaId);

  JornadaException _map(DioException e) {
    final data = e.response?.data;
    if (data is Map && data['error'] is Map) {
      final code = (data['error']['code'] as String?) ?? 'unknown';
      final msg = (data['error']['message'] as String?) ?? 'Error de jornada';
      return JornadaException(code, _friendly(code, msg));
    }
    if (e.response == null) {
      return const JornadaException('network_error', 'Necesitás conexión para abrir o cerrar la jornada.');
    }
    return const JornadaException('unknown', 'No se pudo completar la operación de jornada.');
  }

  String _friendly(String code, String fallback) {
    switch (code) {
      case 'consent_required':
        return 'Necesitás aceptar el consentimiento para abrir la jornada.';
      case 'jornada_closed':
        return 'La jornada está cerrada.';
      default:
        return fallback;
    }
  }
}
