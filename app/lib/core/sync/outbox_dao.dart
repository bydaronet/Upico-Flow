import 'package:sqflite/sqflite.dart';

import 'outbox_item.dart';

/// Data access for the `outbox` table — the durable queue of mutations waiting
/// to reach the BFF. FIFO by `created_at`.
class OutboxDao {
  OutboxDao(this._db);

  final Database _db;

  Future<void> enqueue(OutboxItem item) async {
    await _db.insert('outbox', item.toDbValues(),
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// Pending items, oldest first. The worker processes them in this order so a
  /// status change queued before a comment is applied before it.
  Future<List<OutboxItem>> pending({int limit = 50}) async {
    final rows = await _db.query(
      'outbox',
      where: "status = 'pending'",
      orderBy: 'created_at ASC',
      limit: limit,
    );
    return rows.map(OutboxItem.fromDb).toList(growable: false);
  }

  Future<int> pendingCount() async {
    final rows = await _db
        .rawQuery("SELECT COUNT(*) AS c FROM outbox WHERE status = 'pending'");
    return Sqflite.firstIntValue(rows) ?? 0;
  }

  /// Pending items for one ticket — used to clear a ticket's "sin enviar" flag
  /// only when ITS queue (not the whole outbox) has drained.
  Future<int> pendingCountForTicket(String ticketId) async {
    final rows = await _db.rawQuery(
      "SELECT COUNT(*) AS c FROM outbox WHERE status = 'pending' AND ticket_id = ?",
      [ticketId],
    );
    return Sqflite.firstIntValue(rows) ?? 0;
  }

  Future<void> markDone(String id) async {
    await _db.update('outbox', {'status': 'done'},
        where: 'id = ?', whereArgs: [id]);
  }

  /// Marks a permanently-failed item (e.g. a 4xx the server will never accept),
  /// so the worker stops retrying it and the UI can surface it.
  Future<void> markDead(String id, String error) async {
    await _db.update(
      'outbox',
      {'status': 'dead', 'last_error': error},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Records a transient failure (network/5xx): bumps the attempt counter and
  /// keeps the item pending for the next sync pass.
  Future<void> recordFailure(String id, int attempts, String error) async {
    await _db.update(
      'outbox',
      {'attempts': attempts + 1, 'last_error': error},
      where: 'id = ?',
      whereArgs: [id],
    );
  }
}
