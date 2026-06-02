import 'dart:convert';

/// The kinds of mutation the outbox can carry. Each maps to a BFF call the sync
/// worker knows how to replay. New sprints add new kinds here.
enum OutboxKind {
  ticketPatch, // PATCH /v1/tickets/{id}
  ticketComment, // POST  /v1/tickets/{id}/comments
  ticketPhoto, // POST  /v1/tickets/{id}/photos  (Sprint 2)
  ticketMaterial, // POST  /v1/tickets/{id}/materials (Sprint 2)
  jornadaOpen, // POST  /v1/jornada/open  (Sprint 3)
  jornadaClose, // POST  /v1/jornada/{id}/close (Sprint 3)
  geoPing, // POST  /v1/jornada/{id}/locations (Sprint 3)
  unknown;

  String get wire => name;

  static OutboxKind fromWire(String? v) {
    for (final k in OutboxKind.values) {
      if (k.name == v) return k;
    }
    return OutboxKind.unknown;
  }
}

/// One queued mutation. The worker drains these in FIFO order, stamping each BFF
/// call with [idempotencyKey] so a retry after a lost ACK never duplicates work.
class OutboxItem {
  const OutboxItem({
    required this.id,
    required this.kind,
    required this.payload,
    required this.idempotencyKey,
    required this.createdAt,
    this.ticketId,
    this.attempts = 0,
    this.lastError,
    this.status = 'pending',
  });

  final String id;
  final String? ticketId;
  final OutboxKind kind;
  final Map<String, dynamic> payload;
  final String idempotencyKey;
  final DateTime createdAt;
  final int attempts;
  final String? lastError;
  final String status; // pending | done | dead

  factory OutboxItem.fromDb(Map<String, Object?> row) {
    return OutboxItem(
      id: row['id'] as String,
      ticketId: row['ticket_id'] as String?,
      kind: OutboxKind.fromWire(row['kind'] as String?),
      payload: _decode(row['payload'] as String?),
      idempotencyKey: row['idempotency_key'] as String,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
          (row['created_at'] as int? ?? 0)),
      attempts: row['attempts'] as int? ?? 0,
      lastError: row['last_error'] as String?,
      status: row['status'] as String? ?? 'pending',
    );
  }

  Map<String, Object?> toDbValues() => <String, Object?>{
        'id': id,
        'ticket_id': ticketId,
        'kind': kind.wire,
        'payload': jsonEncode(payload),
        'idempotency_key': idempotencyKey,
        'created_at': createdAt.millisecondsSinceEpoch,
        'attempts': attempts,
        'last_error': lastError,
        'status': status,
      };

  static Map<String, dynamic> _decode(String? raw) {
    if (raw == null || raw.isEmpty) return <String, dynamic>{};
    final decoded = jsonDecode(raw);
    return decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
  }
}
