import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upico_flow/features/tickets/domain/ticket.dart';
import 'package:upico_flow/shared/widgets/status_chip.dart';

Widget _wrap(Widget child) {
  return MaterialApp(
    home: Scaffold(body: Center(child: child)),
  );
}

void main() {
  group('StatusChip', () {
    testWidgets('renders a label for every status value', (tester) async {
      for (final status in TicketStatus.values) {
        await tester.pumpWidget(_wrap(StatusChip(status: status)));
        await tester.pumpAndSettle();

        // The chip shows the human label for the status.
        expect(
          find.text(status.label),
          findsOneWidget,
          reason: 'StatusChip should render the label for $status',
        );
      }
    });

    testWidgets('uses a colored container background', (tester) async {
      await tester.pumpWidget(
        _wrap(const StatusChip(status: TicketStatus.abierto)),
      );
      await tester.pumpAndSettle();

      final container = tester.widget<Container>(
        find.ancestor(
          of: find.text(TicketStatus.abierto.label),
          matching: find.byType(Container),
        ),
      );
      final decoration = container.decoration as BoxDecoration;
      expect(decoration.color, isNotNull);
    });
  });

  group('PriorityBadge', () {
    testWidgets('renders a label for every priority value', (tester) async {
      for (final priority in TicketPriority.values) {
        await tester.pumpWidget(_wrap(PriorityBadge(priority: priority)));
        await tester.pumpAndSettle();

        expect(
          find.text(priority.label),
          findsOneWidget,
          reason: 'PriorityBadge should render the label for $priority',
        );
      }
    });
  });
}
