import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../shared/widgets/status_chip.dart';
import '../../../shared/widgets/sync_banner.dart';
import '../../auth/application/auth_controller.dart';
import '../../jornada/presentation/jornada_bar.dart';
import '../application/tickets_controller.dart';
import '../domain/ticket.dart';

/// "Mis OTs" — the technician's assigned work orders.
class MisOtsScreen extends ConsumerWidget {
  const MisOtsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ticketsAsync = ref.watch(ticketsControllerProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Mis OTs'),
        actions: <Widget>[
          IconButton(
            tooltip: 'Cerrar sesión',
            icon: const Icon(Icons.logout),
            onPressed: () => _confirmLogout(context, ref),
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          const JornadaBar(),
          const SyncBanner(),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () =>
                  ref.read(ticketsControllerProvider.notifier).refresh(),
              child: ticketsAsync.when(
                loading: () => const _LoadingState(),
                error: (error, _) => _ErrorState(
                  message: _messageFor(error),
                  onRetry: () =>
                      ref.read(ticketsControllerProvider.notifier).refresh(),
                ),
                data: (tickets) => tickets.isEmpty
                    ? const _EmptyState()
                    : _TicketList(tickets: tickets),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmLogout(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cerrar sesión'),
        content: const Text('¿Seguro que querés salir?'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Salir'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref.read(authControllerProvider.notifier).logout();
    }
  }

  String _messageFor(Object error) {
    // Repository exceptions expose a `.message`; fall back to a generic copy.
    final dynamic e = error;
    try {
      final message = e.message;
      if (message is String && message.isNotEmpty) return message;
    } catch (_) {
      // Not one of our typed exceptions.
    }
    return 'No se pudieron cargar las OTs.';
  }
}

class _TicketList extends StatelessWidget {
  const _TicketList({required this.tickets});

  final List<Ticket> tickets;

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      // Always scrollable so pull-to-refresh works even with few items.
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: tickets.length,
      itemBuilder: (context, index) => _TicketCard(ticket: tickets[index]),
    );
  }
}

class _TicketCard extends StatelessWidget {
  const _TicketCard({required this.ticket});

  final Ticket ticket;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => context.push('/tickets/${ticket.id}'),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(
                    child: Text(
                      ticket.title.isEmpty ? 'Sin título' : ticket.title,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  if (ticket.hasPending) ...<Widget>[
                    const _CardPendingDot(),
                    const SizedBox(width: 8),
                  ],
                  const SizedBox(width: 4),
                  StatusChip(status: ticket.status),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  const Icon(Icons.person_outline,
                      size: 20, color: Color(0xFF334155)),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      ticket.customerName ?? ticket.customerId,
                      style: theme.textTheme.bodyLarge,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  PriorityBadge(priority: ticket.priority),
                  _MetaChip(
                    icon: Icons.category_outlined,
                    label: ticket.category.label,
                  ),
                  if (ticket.scheduledDate != null)
                    _MetaChip(
                      icon: Icons.event,
                      label: _formatDate(ticket.scheduledDate!),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Formats a (possibly UTC) timestamp to local `dd/MM HH:mm` without intl.
  static String _formatDate(DateTime date) {
    final local = date.toLocal();
    final dd = local.day.toString().padLeft(2, '0');
    final mm = local.month.toString().padLeft(2, '0');
    final hh = local.hour.toString().padLeft(2, '0');
    final min = local.minute.toString().padLeft(2, '0');
    return '$dd/$mm $hh:$min';
  }
}

class _MetaChip extends StatelessWidget {
  const _MetaChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFCBD5E1)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 16, color: const Color(0xFF334155)),
          const SizedBox(width: 5),
          Text(
            label,
            style: const TextStyle(
              color: Color(0xFF1E293B),
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

/// Small amber dot marking an OT with local, not-yet-synced changes.
class _CardPendingDot extends StatelessWidget {
  const _CardPendingDot();

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Cambios sin enviar',
      child: Container(
        width: 12,
        height: 12,
        decoration: const BoxDecoration(
          color: Color(0xFFF59E0B),
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}

class _LoadingState extends StatelessWidget {
  const _LoadingState();

  @override
  Widget build(BuildContext context) {
    // Scrollable so RefreshIndicator still works while loading.
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: const <Widget>[
        SizedBox(height: 120),
        Center(child: CircularProgressIndicator()),
        SizedBox(height: 16),
        Center(
          child: Text(
            'Cargando tus OTs…',
            style: TextStyle(fontSize: 16, color: Color(0xFF334155)),
          ),
        ),
      ],
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: const <Widget>[
        SizedBox(height: 100),
        Icon(Icons.inbox_outlined, size: 72, color: Color(0xFF94A3B8)),
        SizedBox(height: 16),
        Center(
          child: Text(
            'No tenés OTs asignadas',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: Color(0xFF1E293B),
            ),
          ),
        ),
        SizedBox(height: 8),
        Center(
          child: Text(
            'Deslizá para actualizar',
            style: TextStyle(fontSize: 16, color: Color(0xFF334155)),
          ),
        ),
      ],
    );
  }
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 24),
      children: <Widget>[
        const SizedBox(height: 100),
        const Icon(Icons.cloud_off, size: 72, color: Color(0xFFB91C1C)),
        const SizedBox(height: 16),
        Text(
          message,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: Color(0xFF1E293B),
          ),
        ),
        const SizedBox(height: 20),
        Center(
          child: FilledButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh),
            label: const Text('Reintentar'),
          ),
        ),
      ],
    );
  }
}
