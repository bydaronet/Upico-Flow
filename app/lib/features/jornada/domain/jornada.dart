/// A work shift (jornada). Geolocation runs ONLY while a jornada is open and the
/// technician consented (CLAUDE.md rule 6). Mirrors the BFF `jornadaDTO`.
class Jornada {
  const Jornada({
    required this.id,
    required this.startedAt,
    required this.consent,
    this.endedAt,
  });

  final String id;
  final DateTime startedAt;
  final DateTime? endedAt;
  final bool consent;

  bool get isOpen => endedAt == null;

  factory Jornada.fromJson(Map<String, dynamic> json) {
    return Jornada(
      id: (json['id'] as String?) ?? '',
      startedAt: _date(json['startedAt']) ?? DateTime.now(),
      endedAt: _date(json['endedAt']),
      consent: (json['consent'] as bool?) ?? false,
    );
  }

  factory Jornada.fromDb(Map<String, Object?> row) {
    return Jornada(
      id: row['id'] as String? ?? '',
      startedAt: _date(row['started_at']) ?? DateTime.now(),
      endedAt: _date(row['ended_at']),
      // A locally-stored jornada was only ever created after consent.
      consent: true,
    );
  }

  Map<String, Object?> toDbValues() => <String, Object?>{
        'id': id,
        'server_id': id,
        'started_at': startedAt.toIso8601String(),
        'ended_at': endedAt?.toIso8601String(),
        'status': isOpen ? 'open' : 'closed',
        'pending': 0,
      };

  static DateTime? _date(Object? v) {
    if (v is String && v.isNotEmpty) return DateTime.tryParse(v);
    return null;
  }
}
