/// A photo attached to an OT (field evidence). Lives in the BFF (v4 has none),
/// linked by ticket id. While [pending] it exists only locally ([localPath]
/// points at the captured file) and is queued in the outbox; once uploaded it
/// carries a [serverId] and a [url] to fetch the bytes from the BFF.
class TicketPhoto {
  const TicketPhoto({
    required this.ticketId,
    this.localId,
    this.serverId,
    this.localPath,
    this.url,
    this.caption,
    this.kind = 'general',
    this.createdAt,
    this.pending = false,
  });

  final int? localId;
  final String? serverId;
  final String ticketId;
  final String? localPath;
  final String? url;
  final String? caption;
  final String kind; // antes | despues | cierre | general
  final DateTime? createdAt;
  final bool pending;

  factory TicketPhoto.fromJson(String ticketId, Map<String, dynamic> json) {
    return TicketPhoto(
      ticketId: ticketId,
      serverId: json['id'] as String?,
      url: json['url'] as String?,
      caption: json['caption'] as String?,
      kind: (json['kind'] as String?) ?? 'general',
      createdAt: _date(json['createdAt']),
    );
  }

  factory TicketPhoto.fromDb(Map<String, Object?> row) {
    return TicketPhoto(
      localId: row['local_id'] as int?,
      serverId: row['server_id'] as String?,
      ticketId: row['ticket_id'] as String? ?? '',
      localPath: row['local_path'] as String?,
      url: row['url'] as String?,
      caption: row['caption'] as String?,
      kind: row['kind'] as String? ?? 'general',
      createdAt: _date(row['created_at']),
      pending: (row['pending'] as int? ?? 0) == 1,
    );
  }

  static DateTime? _date(Object? v) {
    if (v is String && v.isNotEmpty) return DateTime.tryParse(v);
    return null;
  }
}
