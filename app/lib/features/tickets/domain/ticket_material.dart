/// A material/insumo used on a visit. Lives in the BFF, linked by ticket id.
/// While [pending] it's local-only and queued in the outbox.
class TicketMaterial {
  const TicketMaterial({
    required this.ticketId,
    required this.name,
    required this.quantity,
    this.localId,
    this.serverId,
    this.sku,
    this.unit,
    this.createdAt,
    this.pending = false,
  });

  final int? localId;
  final String? serverId;
  final String ticketId;
  final String? sku;
  final String name;
  final double quantity;
  final String? unit;
  final DateTime? createdAt;
  final bool pending;

  factory TicketMaterial.fromJson(String ticketId, Map<String, dynamic> json) {
    return TicketMaterial(
      ticketId: ticketId,
      serverId: json['id'] as String?,
      sku: json['sku'] as String?,
      name: (json['name'] as String?) ?? '',
      quantity: (json['quantity'] as num?)?.toDouble() ?? 1,
      unit: json['unit'] as String?,
      createdAt: _date(json['createdAt']),
    );
  }

  factory TicketMaterial.fromDb(Map<String, Object?> row) {
    return TicketMaterial(
      localId: row['local_id'] as int?,
      serverId: row['server_id'] as String?,
      ticketId: row['ticket_id'] as String? ?? '',
      sku: row['sku'] as String?,
      name: row['name'] as String? ?? '',
      quantity: (row['quantity'] as num?)?.toDouble() ?? 1,
      unit: row['unit'] as String?,
      createdAt: _date(row['created_at']),
      pending: (row['pending'] as int? ?? 0) == 1,
    );
  }

  static DateTime? _date(Object? v) {
    if (v is String && v.isNotEmpty) return DateTime.tryParse(v);
    return null;
  }
}
