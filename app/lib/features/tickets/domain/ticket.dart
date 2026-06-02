/// Ticket (Orden de Trabajo / OT) domain model.
///
/// Hand-written `fromJson` — no codegen. Fields are camelCase per
/// `docs/API_CONTRACT.md`. Enums carry a safe `unknown` fallback so an
/// unexpected value from the BFF never crashes the list.
library;

/// OT lifecycle status. Wire values are snake_case strings.
enum TicketStatus {
  abierto,
  enProgreso,
  esperando,
  resuelto,
  cerrado,
  unknown;

  /// Wire value (matches v4 / the contract).
  String get wire {
    switch (this) {
      case TicketStatus.abierto:
        return 'abierto';
      case TicketStatus.enProgreso:
        return 'en_progreso';
      case TicketStatus.esperando:
        return 'esperando';
      case TicketStatus.resuelto:
        return 'resuelto';
      case TicketStatus.cerrado:
        return 'cerrado';
      case TicketStatus.unknown:
        return 'unknown';
    }
  }

  /// Short human-readable label (Spanish, for technicians).
  String get label {
    switch (this) {
      case TicketStatus.abierto:
        return 'Abierto';
      case TicketStatus.enProgreso:
        return 'En progreso';
      case TicketStatus.esperando:
        return 'Esperando';
      case TicketStatus.resuelto:
        return 'Resuelto';
      case TicketStatus.cerrado:
        return 'Cerrado';
      case TicketStatus.unknown:
        return 'Desconocido';
    }
  }

  static TicketStatus fromWire(String? value) {
    switch (value) {
      case 'abierto':
        return TicketStatus.abierto;
      case 'en_progreso':
        return TicketStatus.enProgreso;
      case 'esperando':
        return TicketStatus.esperando;
      case 'resuelto':
        return TicketStatus.resuelto;
      case 'cerrado':
        return TicketStatus.cerrado;
      default:
        return TicketStatus.unknown;
    }
  }
}

/// OT category. Wire values are lowercase strings.
enum TicketCategory {
  instalacion,
  averia,
  corte,
  reconexion,
  mantenimiento,
  reclamo,
  consulta,
  general,
  unknown;

  /// Wire value (v4 uses the lowercase enum name verbatim).
  String get wire => name;

  String get label {
    switch (this) {
      case TicketCategory.instalacion:
        return 'Instalación';
      case TicketCategory.averia:
        return 'Avería';
      case TicketCategory.corte:
        return 'Corte';
      case TicketCategory.reconexion:
        return 'Reconexión';
      case TicketCategory.mantenimiento:
        return 'Mantenimiento';
      case TicketCategory.reclamo:
        return 'Reclamo';
      case TicketCategory.consulta:
        return 'Consulta';
      case TicketCategory.general:
        return 'General';
      case TicketCategory.unknown:
        return 'Otra';
    }
  }

  static TicketCategory fromWire(String? value) {
    switch (value) {
      case 'instalacion':
        return TicketCategory.instalacion;
      case 'averia':
        return TicketCategory.averia;
      case 'corte':
        return TicketCategory.corte;
      case 'reconexion':
        return TicketCategory.reconexion;
      case 'mantenimiento':
        return TicketCategory.mantenimiento;
      case 'reclamo':
        return TicketCategory.reclamo;
      case 'consulta':
        return TicketCategory.consulta;
      case 'general':
        return TicketCategory.general;
      default:
        return TicketCategory.unknown;
    }
  }
}

/// OT priority. Ordered low→high for sorting/visual weight.
enum TicketPriority {
  baja,
  media,
  alta,
  urgente,
  unknown;

  /// Wire value (v4 uses the lowercase enum name verbatim).
  String get wire => name;

  String get label {
    switch (this) {
      case TicketPriority.baja:
        return 'Baja';
      case TicketPriority.media:
        return 'Media';
      case TicketPriority.alta:
        return 'Alta';
      case TicketPriority.urgente:
        return 'Urgente';
      case TicketPriority.unknown:
        return 'Sin definir';
    }
  }

  static TicketPriority fromWire(String? value) {
    switch (value) {
      case 'baja':
        return TicketPriority.baja;
      case 'media':
        return TicketPriority.media;
      case 'alta':
        return TicketPriority.alta;
      case 'urgente':
        return TicketPriority.urgente;
      default:
        return TicketPriority.unknown;
    }
  }
}

class Ticket {
  const Ticket({
    required this.id,
    required this.title,
    required this.status,
    required this.category,
    required this.priority,
    required this.customerId,
    required this.assignedTo,
    required this.createdAt,
    this.customerName,
    this.scheduledDate,
    this.description = '',
    this.serviceId = '',
    this.resolvedAt,
    this.hasPending = false,
  });

  final String id;
  final String title;
  final TicketStatus status;
  final TicketCategory category;
  final TicketPriority priority;
  final String customerId;

  /// Optional per the contract.
  final String? customerName;

  /// Optional per the contract; parsed from an ISO-8601 string.
  final DateTime? scheduledDate;

  final String assignedTo;
  final DateTime createdAt;

  // --- Detail-only fields (Sprint 1). Empty/null on list rows. ---
  final String description;
  final String serviceId;
  final DateTime? resolvedAt;

  /// True when there are local, not-yet-synced changes for this ticket (e.g. an
  /// optimistic status change still sitting in the outbox).
  final bool hasPending;

  factory Ticket.fromJson(Map<String, dynamic> json) {
    return Ticket(
      id: (json['id'] as String?) ?? '',
      title: (json['title'] as String?) ?? '',
      status: TicketStatus.fromWire(json['status'] as String?),
      category: TicketCategory.fromWire(json['category'] as String?),
      priority: TicketPriority.fromWire(json['priority'] as String?),
      customerId: (json['customerId'] as String?) ?? '',
      customerName: json['customerName'] as String?,
      scheduledDate: _parseDate(json['scheduledDate']),
      assignedTo: (json['assignedTo'] as String?) ?? '',
      createdAt: _parseDate(json['createdAt']) ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      description: (json['description'] as String?) ?? '',
      serviceId: (json['serviceId'] as String?) ?? '',
      resolvedAt: _parseDate(json['resolvedAt']),
    );
  }

  /// Builds a Ticket from a `tickets` table row.
  factory Ticket.fromDb(Map<String, Object?> row) {
    return Ticket(
      id: row['id'] as String? ?? '',
      title: row['title'] as String? ?? '',
      status: TicketStatus.fromWire(row['status'] as String?),
      category: TicketCategory.fromWire(row['category'] as String?),
      priority: TicketPriority.fromWire(row['priority'] as String?),
      customerId: row['customer_id'] as String? ?? '',
      customerName: row['customer_name'] as String?,
      scheduledDate: _parseDate(row['scheduled_date']),
      assignedTo: row['assigned_to'] as String? ?? '',
      createdAt: _parseDate(row['created_at']) ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      description: row['description'] as String? ?? '',
      serviceId: row['service_id'] as String? ?? '',
      resolvedAt: _parseDate(row['resolved_at']),
      hasPending: (row['has_pending'] as int? ?? 0) == 1,
    );
  }

  /// Maps to a `tickets` table row (without bookkeeping columns the DAO sets).
  Map<String, Object?> toDbValues() {
    return <String, Object?>{
      'id': id,
      'title': title,
      'description': description,
      'status': status.wire,
      'category': category.wire,
      'priority': priority.wire,
      'customer_id': customerId,
      'customer_name': customerName,
      'service_id': serviceId,
      'scheduled_date': scheduledDate?.toIso8601String(),
      'resolved_at': resolvedAt?.toIso8601String(),
      'assigned_to': assignedTo,
      'created_at': createdAt.toIso8601String(),
      'has_pending': hasPending ? 1 : 0,
    };
  }

  Ticket copyWith({
    TicketStatus? status,
    TicketPriority? priority,
    TicketCategory? category,
    String? title,
    String? description,
    bool? hasPending,
  }) {
    return Ticket(
      id: id,
      title: title ?? this.title,
      status: status ?? this.status,
      category: category ?? this.category,
      priority: priority ?? this.priority,
      customerId: customerId,
      assignedTo: assignedTo,
      createdAt: createdAt,
      customerName: customerName,
      scheduledDate: scheduledDate,
      description: description ?? this.description,
      serviceId: serviceId,
      resolvedAt: resolvedAt,
      hasPending: hasPending ?? this.hasPending,
    );
  }

  /// Parses an ISO-8601 timestamp; returns null on absent/blank/invalid input.
  static DateTime? _parseDate(Object? value) {
    if (value is String && value.isNotEmpty) {
      return DateTime.tryParse(value);
    }
    return null;
  }
}
