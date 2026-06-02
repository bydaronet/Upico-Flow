import 'package:flutter/material.dart';

import '../../features/tickets/domain/ticket.dart';

/// Visual style (background + foreground) for a status, picked for strong
/// contrast outdoors. All pairs target ≥ 4.5:1 contrast.
class _ChipColors {
  const _ChipColors(this.background, this.foreground);
  final Color background;
  final Color foreground;
}

/// High-contrast, sunlight-readable status chip for OT lists.
///
/// Colors are bold and saturated; text is always either near-black on a light
/// fill or white on a dark fill — never low-contrast.
class StatusChip extends StatelessWidget {
  const StatusChip({super.key, required this.status});

  final TicketStatus status;

  static _ChipColors _colorsFor(TicketStatus status) {
    switch (status) {
      case TicketStatus.abierto:
        // Strong blue fill, white text.
        return const _ChipColors(Color(0xFF0369A1), Colors.white);
      case TicketStatus.enProgreso:
        // Amber fill, near-black text (amber + white is unreadable).
        return const _ChipColors(Color(0xFFF59E0B), Color(0xFF1C1400));
      case TicketStatus.esperando:
        // Violet fill, white text.
        return const _ChipColors(Color(0xFF6D28D9), Colors.white);
      case TicketStatus.resuelto:
        // Green fill, white text.
        return const _ChipColors(Color(0xFF15803D), Colors.white);
      case TicketStatus.cerrado:
        // Dark slate fill, white text.
        return const _ChipColors(Color(0xFF1E293B), Colors.white);
      case TicketStatus.unknown:
        return const _ChipColors(Color(0xFF475569), Colors.white);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = _colorsFor(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: colors.background,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        status.label,
        style: TextStyle(
          color: colors.foreground,
          fontSize: 14,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

/// Bold priority badge. Mirrors the chip styling but for [TicketPriority].
class PriorityBadge extends StatelessWidget {
  const PriorityBadge({super.key, required this.priority});

  final TicketPriority priority;

  static _ChipColors _colorsFor(TicketPriority priority) {
    switch (priority) {
      case TicketPriority.baja:
        return const _ChipColors(Color(0xFFE2E8F0), Color(0xFF1E293B));
      case TicketPriority.media:
        return const _ChipColors(Color(0xFF0E7490), Colors.white);
      case TicketPriority.alta:
        return const _ChipColors(Color(0xFFC2410C), Colors.white);
      case TicketPriority.urgente:
        return const _ChipColors(Color(0xFFB91C1C), Colors.white);
      case TicketPriority.unknown:
        return const _ChipColors(Color(0xFFE2E8F0), Color(0xFF1E293B));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = _colorsFor(priority);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: colors.background,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.foreground.withValues(alpha: 0.18)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(Icons.flag, size: 14, color: colors.foreground),
          const SizedBox(width: 4),
          Text(
            priority.label,
            style: TextStyle(
              color: colors.foreground,
              fontSize: 13,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}
