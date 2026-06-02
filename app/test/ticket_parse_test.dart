import 'package:flutter_test/flutter_test.dart';
import 'package:upico_flow/features/tickets/domain/ticket.dart';

void main() {
  group('Ticket.fromJson', () {
    test('parses a full ticket from the API_CONTRACT example', () {
      final json = <String, dynamic>{
        'id': 'T-1024',
        'title': 'Sin internet en domicilio',
        'status': 'abierto',
        'category': 'averia',
        'priority': 'alta',
        'customerId': 'C-55',
        'customerName': 'Ana Gómez',
        'scheduledDate': '2026-06-03T13:00:00Z',
        'assignedTo': 'u-1',
        'createdAt': '2026-06-02T09:00:00Z',
      };

      final ticket = Ticket.fromJson(json);

      expect(ticket.id, 'T-1024');
      expect(ticket.title, 'Sin internet en domicilio');
      expect(ticket.status, TicketStatus.abierto);
      expect(ticket.category, TicketCategory.averia);
      expect(ticket.priority, TicketPriority.alta);
      expect(ticket.customerId, 'C-55');
      expect(ticket.customerName, 'Ana Gómez');
      expect(ticket.assignedTo, 'u-1');
      expect(ticket.scheduledDate, isNotNull);
      expect(ticket.scheduledDate!.toUtc(),
          DateTime.utc(2026, 6, 3, 13, 0, 0));
      expect(ticket.createdAt.toUtc(), DateTime.utc(2026, 6, 2, 9, 0, 0));
    });

    test('handles missing optional fields (customerName, scheduledDate)', () {
      final json = <String, dynamic>{
        'id': 'T-2',
        'title': 'Mantenimiento',
        'status': 'en_progreso',
        'category': 'mantenimiento',
        'priority': 'media',
        'customerId': 'C-9',
        'assignedTo': 'u-2',
        'createdAt': '2026-06-01T00:00:00Z',
      };

      final ticket = Ticket.fromJson(json);

      expect(ticket.customerName, isNull);
      expect(ticket.scheduledDate, isNull);
      expect(ticket.status, TicketStatus.enProgreso);
      expect(ticket.category, TicketCategory.mantenimiento);
      expect(ticket.priority, TicketPriority.media);
    });

    test('maps the en_progreso wire value to its enum (and back)', () {
      expect(TicketStatus.fromWire('en_progreso'), TicketStatus.enProgreso);
      expect(TicketStatus.enProgreso.wire, 'en_progreso');
    });

    test('falls back to unknown for unrecognized enum values', () {
      final json = <String, dynamic>{
        'id': 'T-3',
        'title': 'Caso raro',
        'status': 'archivado', // not in the contract
        'category': 'teletransporte', // not in the contract
        'priority': 'critica', // not in the contract
        'customerId': 'C-1',
        'assignedTo': 'u-3',
        'createdAt': 'not-a-date',
      };

      final ticket = Ticket.fromJson(json);

      expect(ticket.status, TicketStatus.unknown);
      expect(ticket.category, TicketCategory.unknown);
      expect(ticket.priority, TicketPriority.unknown);
      // Invalid createdAt falls back to epoch instead of throwing.
      expect(ticket.createdAt, DateTime.fromMillisecondsSinceEpoch(0, isUtc: true));
    });

    test('tolerates entirely missing/null fields without throwing', () {
      final ticket = Ticket.fromJson(<String, dynamic>{});
      expect(ticket.id, '');
      expect(ticket.title, '');
      expect(ticket.status, TicketStatus.unknown);
      expect(ticket.scheduledDate, isNull);
    });
  });
}
