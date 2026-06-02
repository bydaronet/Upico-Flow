import 'package:flutter_test/flutter_test.dart';
import 'package:upico_flow/features/tickets/domain/ticket.dart';
import 'package:upico_flow/features/tickets/domain/ticket_comment.dart';

void main() {
  group('Ticket detail', () {
    test('parses detail-only fields from the contract example', () {
      final json = <String, dynamic>{
        'id': 'T-1024',
        'title': 'Sin internet',
        'description': 'Corte total',
        'status': 'abierto',
        'category': 'averia',
        'priority': 'alta',
        'customerId': 'C-55',
        'customerName': 'Ana Gómez',
        'serviceId': 'S-9',
        'scheduledDate': '2026-06-03T13:00:00Z',
        'resolvedAt': '',
        'assignedTo': 'u-1',
        'createdAt': '2026-06-02T09:00:00Z',
      };
      final t = Ticket.fromJson(json);
      expect(t.description, 'Corte total');
      expect(t.serviceId, 'S-9');
      expect(t.resolvedAt, isNull);
    });

    test('round-trips through the DB row mapping', () {
      final t = Ticket.fromJson(<String, dynamic>{
        'id': 'T-1',
        'title': 'x',
        'status': 'en_progreso',
        'category': 'instalacion',
        'priority': 'media',
        'customerId': 'C-1',
        'description': 'desc',
        'serviceId': 'S-1',
        'assignedTo': 'u-1',
        'createdAt': '2026-06-02T09:00:00Z',
      });
      final back = Ticket.fromDb(t.toDbValues());
      expect(back.id, 'T-1');
      expect(back.status, TicketStatus.enProgreso);
      expect(back.description, 'desc');
      expect(back.serviceId, 'S-1');
    });

    test('copyWith flips status and pending flag without losing fields', () {
      final t = Ticket.fromJson(<String, dynamic>{
        'id': 'T-1', 'title': 'Tarea', 'status': 'abierto',
        'category': 'averia', 'priority': 'alta', 'customerId': 'C-1',
        'assignedTo': 'u-1', 'createdAt': '2026-06-02T09:00:00Z',
      });
      final updated = t.copyWith(status: TicketStatus.resuelto, hasPending: true);
      expect(updated.status, TicketStatus.resuelto);
      expect(updated.hasPending, isTrue);
      expect(updated.title, 'Tarea');
      expect(updated.customerId, 'C-1');
    });
  });

  group('TicketComment', () {
    test('parses from JSON and from a DB row', () {
      final fromJson = TicketComment.fromJson(<String, dynamic>{
        'id': 'CM-1', 'body': 'hola', 'isInternal': true,
        'authorName': 'Juan', 'createdAt': '2026-06-02T16:00:00Z',
      });
      expect(fromJson.serverId, 'CM-1');
      expect(fromJson.isInternal, isTrue);
      expect(fromJson.pending, isFalse);

      final fromDb = TicketComment.fromDb(<String, Object?>{
        'local_id': 5, 'server_id': null, 'body': 'pendiente',
        'is_internal': 0, 'author_name': 'Juan', 'created_at': null, 'pending': 1,
      });
      expect(fromDb.localId, 5);
      expect(fromDb.pending, isTrue);
      expect(fromDb.isInternal, isFalse);
    });
  });
}
