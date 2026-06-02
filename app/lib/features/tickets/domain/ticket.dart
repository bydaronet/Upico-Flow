/// Ticket (Orden de Trabajo / OT) domain model.
///
/// Hand-written `fromJson` — no codegen. Fields are camelCase per
/// `docs/API_CONTRACT.md`. Enums carry a safe `unknown` fallback so an
/// unexpected value from the BFF never crashes the list.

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
