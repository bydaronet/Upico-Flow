import 'package:flutter_test/flutter_test.dart';
import 'package:upico_flow/core/sync/outbox_item.dart';

void main() {
  group('OutboxItem', () {
    test('round-trips through its DB representation', () {
      final item = OutboxItem(
        id: 'out-1',
        ticketId: 'T-1024',
        kind: OutboxKind.ticketPatch,
        payload: const {'status': 'resuelto'},
        idempotencyKey: 'idem-1',
        createdAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
        attempts: 2,
        lastError: 'boom',
        status: 'pending',
      );

      final row = item.toDbValues();
      final back = OutboxItem.fromDb(row);

      expect(back.id, 'out-1');
      expect(back.ticketId, 'T-1024');
      expect(back.kind, OutboxKind.ticketPatch);
      expect(back.payload['status'], 'resuelto');
      expect(back.idempotencyKey, 'idem-1');
      expect(back.createdAt.millisecondsSinceEpoch, 1700000000000);
      expect(back.attempts, 2);
      expect(back.lastError, 'boom');
      expect(back.status, 'pending');
    });

    test('maps unknown kinds to OutboxKind.unknown', () {
      expect(OutboxKind.fromWire('nope'), OutboxKind.unknown);
      expect(OutboxKind.fromWire('ticketComment'), OutboxKind.ticketComment);
    });

    test('decodes an empty payload safely', () {
      final back = OutboxItem.fromDb(<String, Object?>{
        'id': 'x',
        'kind': 'ticketComment',
        'payload': '',
        'idempotency_key': 'k',
        'created_at': 0,
      });
      expect(back.payload, isEmpty);
      expect(back.kind, OutboxKind.ticketComment);
    });
  });
}
