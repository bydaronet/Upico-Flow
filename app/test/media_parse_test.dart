import 'package:flutter_test/flutter_test.dart';
import 'package:upico_flow/features/tickets/domain/ticket_material.dart';
import 'package:upico_flow/features/tickets/domain/ticket_photo.dart';

void main() {
  group('TicketPhoto', () {
    test('parses from BFF JSON', () {
      final p = TicketPhoto.fromJson('T-1', <String, dynamic>{
        'id': 'ph-1', 'url': '/v1/photos/ph-1', 'kind': 'cierre', 'caption': 'ok',
        'createdAt': '2026-06-02T16:00:00Z',
      });
      expect(p.serverId, 'ph-1');
      expect(p.url, '/v1/photos/ph-1');
      expect(p.kind, 'cierre');
      expect(p.pending, isFalse);
    });

    test('parses a pending local row', () {
      final p = TicketPhoto.fromDb(<String, Object?>{
        'local_id': 3, 'ticket_id': 'T-1', 'local_path': '/data/x.jpg',
        'kind': 'antes', 'pending': 1,
      });
      expect(p.localId, 3);
      expect(p.localPath, '/data/x.jpg');
      expect(p.pending, isTrue);
    });
  });

  group('TicketMaterial', () {
    test('parses quantity as double from JSON and DB', () {
      final fromJson = TicketMaterial.fromJson('T-1', <String, dynamic>{
        'id': 'mt-1', 'name': 'Cable', 'quantity': 2, 'unit': 'm',
      });
      expect(fromJson.quantity, 2.0);
      expect(fromJson.name, 'Cable');

      final fromDb = TicketMaterial.fromDb(<String, Object?>{
        'local_id': 1, 'ticket_id': 'T-1', 'name': 'Cable', 'quantity': 2.5,
        'unit': 'm', 'pending': 1,
      });
      expect(fromDb.quantity, 2.5);
      expect(fromDb.pending, isTrue);
    });
  });
}
