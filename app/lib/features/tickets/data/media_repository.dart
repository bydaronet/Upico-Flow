import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../../core/network/dio_client.dart';
import '../../../core/sync/outbox_dao.dart';
import '../../../core/sync/outbox_item.dart';
import '../../../core/sync/sync_service.dart';
import '../domain/ticket_material.dart';
import '../domain/ticket_photo.dart';
import 'local/media_dao.dart';

final mediaRepositoryProvider = Provider<MediaRepository>((ref) {
  return MediaRepository(
    dio: ref.watch(dioProvider),
    dao: ref.watch(mediaDaoProvider),
    outbox: ref.watch(outboxDaoProvider),
  );
});

/// Downloads a synced photo's bytes through dio (so the bearer token + 401
/// refresh are handled). The BFF returns the url as `/v1/photos/{id}`; we strip
/// the `/v1` because dio's baseUrl already carries it.
final photoBytesProvider = FutureProvider.family<Uint8List, String>((ref, url) async {
  final dio = ref.watch(dioProvider);
  final path = url.startsWith('/v1') ? url.substring(3) : url;
  final resp = await dio.get<List<int>>(
    path,
    options: Options(responseType: ResponseType.bytes),
  );
  return Uint8List.fromList(resp.data ?? const <int>[]);
});

/// Offline-first repository for ticket photos + materials (Sprint 2). Same shape
/// as tickets: reads come from the local cache, mutations are optimistic and
/// queued in the outbox for the sync worker to push.
class MediaRepository {
  MediaRepository({
    required Dio dio,
    required MediaDao dao,
    required OutboxDao outbox,
  })  : _dio = dio,
        _dao = dao,
        _outbox = outbox;

  final Dio _dio;
  final MediaDao _dao;
  final OutboxDao _outbox;
  static const _uuid = Uuid();

  // --- Photos ---

  Future<List<TicketPhoto>> cachedPhotos(String ticketId) => _dao.photosFor(ticketId);

  Future<List<TicketPhoto>> refreshPhotos(String ticketId) async {
    final resp = await _dio.get<Map<String, dynamic>>('/tickets/$ticketId/photos');
    final items = resp.data?['items'];
    final photos = (items is List)
        ? items
            .whereType<Map<String, dynamic>>()
            .map((j) => TicketPhoto.fromJson(ticketId, j))
            .toList(growable: false)
        : const <TicketPhoto>[];
    await _dao.replaceSyncedPhotos(ticketId, photos);
    return _dao.photosFor(ticketId);
  }

  /// Persists the captured file into the app's documents dir (so it survives the
  /// picker's temp cleanup), inserts an optimistic row, and queues the upload.
  Future<void> addPhoto(
    String ticketId, {
    required String sourcePath,
    required String kind,
    String? caption,
  }) async {
    final stored = await _persistCapture(sourcePath);
    final outboxId = _uuid.v4();
    await _dao.insertPendingPhoto(
      ticketId: ticketId,
      localPath: stored,
      kind: kind,
      caption: caption,
      outboxId: outboxId,
    );
    await _outbox.enqueue(OutboxItem(
      id: outboxId,
      ticketId: ticketId,
      kind: OutboxKind.ticketPhoto,
      payload: <String, dynamic>{
        'localPath': stored,
        'kind': kind,
        if (caption != null && caption.isNotEmpty) 'caption': caption,
      },
      idempotencyKey: outboxId,
      createdAt: DateTime.now(),
    ));
  }

  Future<String> _persistCapture(String sourcePath) async {
    final dir = await getApplicationDocumentsDirectory();
    final photosDir = Directory(p.join(dir.path, 'photos'));
    if (!photosDir.existsSync()) {
      photosDir.createSync(recursive: true);
    }
    final ext = p.extension(sourcePath).isNotEmpty ? p.extension(sourcePath) : '.jpg';
    final dest = p.join(photosDir.path, '${_uuid.v4()}$ext');
    await File(sourcePath).copy(dest);
    return dest;
  }

  // --- Materials ---

  Future<List<TicketMaterial>> cachedMaterials(String ticketId) => _dao.materialsFor(ticketId);

  Future<List<TicketMaterial>> refreshMaterials(String ticketId) async {
    final resp = await _dio.get<Map<String, dynamic>>('/tickets/$ticketId/materials');
    final items = resp.data?['items'];
    final materials = (items is List)
        ? items
            .whereType<Map<String, dynamic>>()
            .map((j) => TicketMaterial.fromJson(ticketId, j))
            .toList(growable: false)
        : const <TicketMaterial>[];
    await _dao.replaceSyncedMaterials(ticketId, materials);
    return _dao.materialsFor(ticketId);
  }

  Future<void> addMaterial(
    String ticketId, {
    required String name,
    required double quantity,
    String? sku,
    String? unit,
  }) async {
    final outboxId = _uuid.v4();
    await _dao.insertPendingMaterial(
      ticketId: ticketId,
      name: name,
      quantity: quantity,
      sku: sku,
      unit: unit,
      outboxId: outboxId,
    );
    await _outbox.enqueue(OutboxItem(
      id: outboxId,
      ticketId: ticketId,
      kind: OutboxKind.ticketMaterial,
      payload: <String, dynamic>{
        'name': name,
        'quantity': quantity,
        if (sku != null && sku.isNotEmpty) 'sku': sku,
        if (unit != null && unit.isNotEmpty) 'unit': unit,
      },
      idempotencyKey: outboxId,
      createdAt: DateTime.now(),
    ));
  }
}
