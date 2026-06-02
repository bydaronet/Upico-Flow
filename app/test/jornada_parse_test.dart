import 'package:flutter_test/flutter_test.dart';
import 'package:upico_flow/features/jornada/domain/jornada.dart';

void main() {
  group('Jornada', () {
    test('parses an open shift from BFF JSON', () {
      final j = Jornada.fromJson(<String, dynamic>{
        'id': 'jor-1',
        'startedAt': '2026-06-02T17:00:00Z',
        'endedAt': '',
        'consent': true,
        'status': 'open',
      });
      expect(j.id, 'jor-1');
      expect(j.isOpen, isTrue);
      expect(j.consent, isTrue);
    });

    test('parses a closed shift', () {
      final j = Jornada.fromJson(<String, dynamic>{
        'id': 'jor-2',
        'startedAt': '2026-06-02T08:00:00Z',
        'endedAt': '2026-06-02T17:00:00Z',
        'consent': true,
        'status': 'closed',
      });
      expect(j.isOpen, isFalse);
      expect(j.endedAt, isNotNull);
    });

    test('round-trips through the DB row mapping', () {
      final j = Jornada.fromJson(<String, dynamic>{
        'id': 'jor-3', 'startedAt': '2026-06-02T17:00:00Z', 'consent': true,
      });
      final back = Jornada.fromDb(j.toDbValues());
      expect(back.id, 'jor-3');
      expect(back.isOpen, isTrue);
    });
  });
}
