/// A comment on an OT (técnico's field note). `isInternal` separates an internal
/// note from one the customer can see. When [pending] is true the comment lives
/// only locally and is still queued in the outbox (shown with a "sin enviar"
/// badge); once synced it carries a [serverId].
class TicketComment {
  const TicketComment({
    required this.body,
    required this.isInternal,
    this.localId,
    this.serverId,
    this.authorName,
    this.createdAt,
    this.pending = false,
  });

  final int? localId;
  final String? serverId;
  final String body;
  final bool isInternal;
  final String? authorName;
  final DateTime? createdAt;
  final bool pending;

  factory TicketComment.fromJson(Map<String, dynamic> json) {
    return TicketComment(
      serverId: json['id'] as String?,
      body: (json['body'] as String?) ?? '',
      isInternal: (json['isInternal'] as bool?) ?? false,
      authorName: json['authorName'] as String?,
      createdAt: _date(json['createdAt']),
    );
  }

  factory TicketComment.fromDb(Map<String, Object?> row) {
    return TicketComment(
      localId: row['local_id'] as int?,
      serverId: row['server_id'] as String?,
      body: row['body'] as String? ?? '',
      isInternal: (row['is_internal'] as int? ?? 0) == 1,
      authorName: row['author_name'] as String?,
      createdAt: _date(row['created_at']),
      pending: (row['pending'] as int? ?? 0) == 1,
    );
  }

  static DateTime? _date(Object? v) {
    if (v is String && v.isNotEmpty) return DateTime.tryParse(v);
    return null;
  }
}
