import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/sync/sync_controller.dart';
import '../data/media_repository.dart';
import '../domain/ticket_material.dart';
import '../domain/ticket_photo.dart';

// --- Photos ---

final ticketPhotosControllerProvider = AsyncNotifierProvider.family<
    TicketPhotosController, List<TicketPhoto>, String>(TicketPhotosController.new);

class TicketPhotosController extends FamilyAsyncNotifier<List<TicketPhoto>, String> {
  @override
  Future<List<TicketPhoto>> build(String ticketId) async {
    _id = ticketId;
    ref.listen<SyncStatus>(syncControllerProvider, (prev, next) {
      if (prev?.pending != next.pending && !next.syncing) _reload();
    });
    final cached = await _repo.cachedPhotos(ticketId);
    unawaited(_backgroundRefresh());
    return cached;
  }

  late String _id;
  MediaRepository get _repo => ref.read(mediaRepositoryProvider);
  SyncController get _sync => ref.read(syncControllerProvider.notifier);

  Future<void> _backgroundRefresh() async {
    try {
      state = AsyncData(await _repo.refreshPhotos(_id));
    } catch (_) {/* offline: keep cache */}
  }

  Future<void> _reload() async {
    state = AsyncData(await _repo.cachedPhotos(_id));
  }

  Future<void> refresh() async {
    try {
      state = AsyncData(await _repo.refreshPhotos(_id));
    } catch (_) {
      await _reload();
    }
  }

  Future<void> addPhoto({required String sourcePath, required String kind, String? caption}) async {
    await _repo.addPhoto(_id, sourcePath: sourcePath, kind: kind, caption: caption);
    await _reload();
    unawaited(_sync.notifyEnqueued());
  }
}

// --- Materials ---

final ticketMaterialsControllerProvider = AsyncNotifierProvider.family<
    TicketMaterialsController, List<TicketMaterial>, String>(TicketMaterialsController.new);

class TicketMaterialsController extends FamilyAsyncNotifier<List<TicketMaterial>, String> {
  @override
  Future<List<TicketMaterial>> build(String ticketId) async {
    _id = ticketId;
    ref.listen<SyncStatus>(syncControllerProvider, (prev, next) {
      if (prev?.pending != next.pending && !next.syncing) _reload();
    });
    final cached = await _repo.cachedMaterials(ticketId);
    unawaited(_backgroundRefresh());
    return cached;
  }

  late String _id;
  MediaRepository get _repo => ref.read(mediaRepositoryProvider);
  SyncController get _sync => ref.read(syncControllerProvider.notifier);

  Future<void> _backgroundRefresh() async {
    try {
      state = AsyncData(await _repo.refreshMaterials(_id));
    } catch (_) {/* offline: keep cache */}
  }

  Future<void> _reload() async {
    state = AsyncData(await _repo.cachedMaterials(_id));
  }

  Future<void> refresh() async {
    try {
      state = AsyncData(await _repo.refreshMaterials(_id));
    } catch (_) {
      await _reload();
    }
  }

  Future<void> addMaterial({
    required String name,
    required double quantity,
    String? sku,
    String? unit,
  }) async {
    await _repo.addMaterial(_id, name: name, quantity: quantity, sku: sku, unit: unit);
    await _reload();
    unawaited(_sync.notifyEnqueued());
  }
}
