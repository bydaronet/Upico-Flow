import 'package:sqflite/sqflite.dart';

import '../domain/jornada.dart';

/// Local persistence for the current jornada + queued geo pings (Sprint 3).
class JornadaDao {
  JornadaDao(this._db);

  final Database _db;

  /// Upserts a jornada row (we only ever track the latest one locally).
  Future<void> save(Jornada j) async {
    await _db.insert('jornadas', j.toDbValues(),
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// The currently open jornada, if any.
  Future<Jornada?> currentOpen() async {
    final rows = await _db.query('jornadas',
        where: "status = 'open'", orderBy: 'started_at DESC', limit: 1);
    if (rows.isEmpty) return null;
    return Jornada.fromDb(rows.first);
  }

  /// Marks the local jornada closed (ended_at + status).
  Future<void> markClosed(String id, DateTime endedAt) async {
    await _db.update(
      'jornadas',
      {'ended_at': endedAt.toIso8601String(), 'status': 'closed'},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Inserts a queued geo ping tied to an outbox item.
  Future<int> insertGeoPing({
    required String jornadaId,
    required double lat,
    required double lng,
    double? accuracy,
    required DateTime capturedAt,
    required String outboxId,
  }) {
    return _db.insert('geo_pings', {
      'jornada_id': jornadaId,
      'lat': lat,
      'lng': lng,
      'accuracy': accuracy,
      'captured_at': capturedAt.toIso8601String(),
      'pending': 1,
      'outbox_id': outboxId,
    });
  }

  /// Marks pings synced once the BFF accepted them.
  Future<void> confirmGeoPings(String outboxId) async {
    await _db.update('geo_pings', {'pending': 0},
        where: 'outbox_id = ?', whereArgs: [outboxId]);
  }

  /// How many pings are still queued for an open jornada (for the UI).
  Future<int> pendingPingCount(String jornadaId) async {
    final rows = await _db.rawQuery(
      "SELECT COUNT(*) AS c FROM geo_pings WHERE jornada_id = ? AND pending = 1",
      [jornadaId],
    );
    return Sqflite.firstIntValue(rows) ?? 0;
  }
}
