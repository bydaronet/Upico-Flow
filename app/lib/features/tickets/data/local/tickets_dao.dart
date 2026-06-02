import 'package:sqflite/sqflite.dart';

import '../../domain/ticket.dart';
import '../../domain/ticket_comment.dart';

/// Data access for the `tickets` + `comments` cache tables. The app reads from
/// here first (offline-first); the network only refreshes this cache.
class TicketsDao {
  TicketsDao(this._db);

  final Database _db;

  int get _now => DateTime.now().millisecondsSinceEpoch;

  // --- Tickets ---

  /// Replaces the cached list rows for the tickets that came from the server.
  /// Preserves each row's `has_pending` flag and any detail-only fields that a
  /// list payload doesn't carry (description/service/resolved), so a background
  /// list refresh never wipes locally-known detail or an optimistic change.
  Future<void> upsertList(List<Ticket> tickets) async {
    final batch = _db.batch();
    for (final t in tickets) {
      final values = t.toDbValues()
        ..['cached_at'] = _now
        // Don't trust list-payload pending flag; keep whatever we have.
        ..remove('has_pending')
        // List payload has no description/service/resolved — don't overwrite.
        ..remove('description')
        ..remove('service_id')
        ..remove('resolved_at');
      batch.insert('tickets', {...values, 'detail_cached_at': 0},
          conflictAlgorithm: ConflictAlgorithm.ignore);
      // Update the columns the list DOES own, without clobbering detail fields —
      // and ONLY when there's no pending optimistic change, so a background list
      // refresh can't revert a status the technician changed offline.
      batch.update('tickets', values, where: 'id = ? AND has_pending = 0', whereArgs: [t.id]);
    }
    await batch.commit(noResult: true);
  }

  /// Upserts the full detail of one ticket (overwrites every column).
  Future<void> upsertDetail(Ticket t) async {
    final values = t.toDbValues()
      ..['cached_at'] = _now
      ..['detail_cached_at'] = _now;
    await _db.insert('tickets', values,
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<Ticket>> allTickets() async {
    final rows = await _db.query('tickets', orderBy: 'created_at DESC');
    return rows.map(Ticket.fromDb).toList(growable: false);
  }

  Future<Ticket?> getTicket(String id) async {
    final rows = await _db.query('tickets', where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) return null;
    return Ticket.fromDb(rows.first);
  }

  /// Applies an optimistic field change locally and flags the ticket pending.
  Future<void> applyOptimistic(String id, Map<String, Object?> changes) async {
    await _db.update(
      'tickets',
      {...changes, 'has_pending': 1},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Clears the pending flag once the outbox for this ticket has fully drained.
  Future<void> clearPending(String id) async {
    await _db.update('tickets', {'has_pending': 0}, where: 'id = ?', whereArgs: [id]);
  }

  // --- Comments ---

  Future<List<TicketComment>> commentsFor(String ticketId) async {
    final rows = await _db.query(
      'comments',
      where: 'ticket_id = ?',
      whereArgs: [ticketId],
      orderBy: 'created_at ASC, local_id ASC',
    );
    return rows.map(TicketComment.fromDb).toList(growable: false);
  }

  /// Replaces the synced (non-pending) comments for a ticket with the server's
  /// set, leaving locally-pending comments untouched so they keep showing.
  Future<void> replaceSyncedComments(String ticketId, List<TicketComment> comments) async {
    final batch = _db.batch();
    batch.delete('comments', where: 'ticket_id = ? AND pending = 0', whereArgs: [ticketId]);
    for (final c in comments) {
      batch.insert('comments', {
        'server_id': c.serverId,
        'ticket_id': ticketId,
        'body': c.body,
        'is_internal': c.isInternal ? 1 : 0,
        'author_name': c.authorName,
        'created_at': c.createdAt?.toIso8601String(),
        'pending': 0,
      });
    }
    await batch.commit(noResult: true);
  }

  /// Inserts an optimistic, not-yet-synced comment tied to an outbox item.
  Future<int> insertPendingComment({
    required String ticketId,
    required String body,
    required bool isInternal,
    required String outboxId,
    String? authorName,
  }) async {
    return _db.insert('comments', {
      'ticket_id': ticketId,
      'body': body,
      'is_internal': isInternal ? 1 : 0,
      'author_name': authorName,
      'created_at': DateTime.now().toIso8601String(),
      'pending': 1,
      'outbox_id': outboxId,
    });
  }

  /// Promotes a pending comment to synced once the BFF confirms it.
  Future<void> confirmComment(String outboxId, String? serverId) async {
    await _db.update(
      'comments',
      {'pending': 0, 'server_id': serverId},
      where: 'outbox_id = ?',
      whereArgs: [outboxId],
    );
  }
}
