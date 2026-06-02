import 'package:sqflite/sqflite.dart';

import '../../domain/ticket_material.dart';
import '../../domain/ticket_photo.dart';

/// Data access for the `ticket_photos` + `ticket_materials` cache tables
/// (Sprint 2). Same offline-first shape as comments: pending rows are local and
/// queued in the outbox; synced rows mirror the BFF.
class MediaDao {
  MediaDao(this._db);

  final Database _db;

  // --- Photos ---

  Future<List<TicketPhoto>> photosFor(String ticketId) async {
    final rows = await _db.query('ticket_photos',
        where: 'ticket_id = ?', whereArgs: [ticketId], orderBy: 'created_at DESC, local_id DESC');
    return rows.map(TicketPhoto.fromDb).toList(growable: false);
  }

  Future<int> insertPendingPhoto({
    required String ticketId,
    required String localPath,
    required String kind,
    required String outboxId,
    String? caption,
  }) {
    return _db.insert('ticket_photos', {
      'ticket_id': ticketId,
      'local_path': localPath,
      'kind': kind,
      'caption': caption,
      'created_at': DateTime.now().toIso8601String(),
      'pending': 1,
      'outbox_id': outboxId,
    });
  }

  Future<void> confirmPhoto(String outboxId, {String? serverId, String? url}) async {
    await _db.update(
      'ticket_photos',
      {'pending': 0, 'server_id': serverId, 'url': url},
      where: 'outbox_id = ?',
      whereArgs: [outboxId],
    );
  }

  /// Replaces synced photos for a ticket with the server set, keeping pending
  /// (not-yet-uploaded) ones so they stay visible.
  Future<void> replaceSyncedPhotos(String ticketId, List<TicketPhoto> photos) async {
    final batch = _db.batch();
    batch.delete('ticket_photos', where: 'ticket_id = ? AND pending = 0', whereArgs: [ticketId]);
    for (final p in photos) {
      batch.insert('ticket_photos', {
        'server_id': p.serverId,
        'ticket_id': ticketId,
        'url': p.url,
        'caption': p.caption,
        'kind': p.kind,
        'created_at': p.createdAt?.toIso8601String(),
        'pending': 0,
      });
    }
    await batch.commit(noResult: true);
  }

  // --- Materials ---

  Future<List<TicketMaterial>> materialsFor(String ticketId) async {
    final rows = await _db.query('ticket_materials',
        where: 'ticket_id = ?', whereArgs: [ticketId], orderBy: 'created_at DESC, local_id DESC');
    return rows.map(TicketMaterial.fromDb).toList(growable: false);
  }

  Future<int> insertPendingMaterial({
    required String ticketId,
    required String name,
    required double quantity,
    required String outboxId,
    String? sku,
    String? unit,
  }) {
    return _db.insert('ticket_materials', {
      'ticket_id': ticketId,
      'sku': sku,
      'name': name,
      'quantity': quantity,
      'unit': unit,
      'created_at': DateTime.now().toIso8601String(),
      'pending': 1,
      'outbox_id': outboxId,
    });
  }

  Future<void> confirmMaterial(String outboxId, String? serverId) async {
    await _db.update(
      'ticket_materials',
      {'pending': 0, 'server_id': serverId},
      where: 'outbox_id = ?',
      whereArgs: [outboxId],
    );
  }

  Future<void> replaceSyncedMaterials(String ticketId, List<TicketMaterial> materials) async {
    final batch = _db.batch();
    batch.delete('ticket_materials', where: 'ticket_id = ? AND pending = 0', whereArgs: [ticketId]);
    for (final m in materials) {
      batch.insert('ticket_materials', {
        'server_id': m.serverId,
        'ticket_id': ticketId,
        'sku': m.sku,
        'name': m.name,
        'quantity': m.quantity,
        'unit': m.unit,
        'created_at': m.createdAt?.toIso8601String(),
        'pending': 0,
      });
    }
    await batch.commit(noResult: true);
  }
}
