import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/widgets/status_chip.dart';
import '../../../shared/widgets/sync_banner.dart';
import '../application/ticket_detail_controller.dart';
import '../data/tickets_repository.dart';
import '../domain/ticket.dart';
import '../domain/ticket_comment.dart';
import 'widgets/materials_section.dart';
import 'widgets/photos_section.dart';

/// Detail of a single OT: header, status switcher, and comment thread. Fully
/// offline-aware — status changes and comments are applied optimistically and
/// flagged "sin enviar" until the outbox drains.
class OtDetailScreen extends ConsumerWidget {
  const OtDetailScreen({super.key, required this.ticketId});

  final String ticketId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detailAsync = ref.watch(ticketDetailControllerProvider(ticketId));

    return Scaffold(
      appBar: AppBar(
        title: Text('OT $ticketId'),
        actions: <Widget>[
          IconButton(
            tooltip: 'Actualizar',
            icon: const Icon(Icons.refresh),
            onPressed: () =>
                ref.read(ticketDetailControllerProvider(ticketId).notifier).refresh(),
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          const SyncBanner(),
          Expanded(
            child: detailAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => _DetailError(
                message: _messageFor(error),
                onRetry: () => ref
                    .read(ticketDetailControllerProvider(ticketId).notifier)
                    .refresh(),
              ),
              data: (detail) => _DetailBody(ticketId: ticketId, detail: detail),
            ),
          ),
        ],
      ),
    );
  }

  String _messageFor(Object error) {
    if (error is TicketsException) return error.message;
    return 'No se pudo cargar la OT.';
  }
}

class _DetailBody extends ConsumerWidget {
  const _DetailBody({required this.ticketId, required this.detail});

  final String ticketId;
  final TicketDetail detail;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ticket = detail.ticket;
    return RefreshIndicator(
      onRefresh: () =>
          ref.read(ticketDetailControllerProvider(ticketId).notifier).refresh(),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: <Widget>[
          _HeaderCard(ticket: ticket),
          const SizedBox(height: 20),
          const _SectionLabel('Estado'),
          const SizedBox(height: 8),
          _StatusSwitcher(
            current: ticket.status,
            onChanged: (s) => ref
                .read(ticketDetailControllerProvider(ticketId).notifier)
                .changeStatus(s),
          ),
          const SizedBox(height: 24),
          PhotosSection(ticketId: ticketId),
          const SizedBox(height: 24),
          MaterialsSection(ticketId: ticketId),
          const SizedBox(height: 24),
          _SectionLabel('Comentarios (${detail.comments.length})'),
          const SizedBox(height: 8),
          _CommentComposer(
            onSend: (body, isInternal) => ref
                .read(ticketDetailControllerProvider(ticketId).notifier)
                .addComment(body: body, isInternal: isInternal),
          ),
          const SizedBox(height: 12),
          if (detail.comments.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('Todavía no hay comentarios.',
                  style: TextStyle(color: Color(0xFF334155), fontSize: 16)),
            )
          else
            ...detail.comments.map((c) => _CommentTile(key: ValueKey(c.localId ?? c.serverId), comment: c)),
        ],
      ),
    );
  }
}

class _HeaderCard extends StatelessWidget {
  const _HeaderCard({required this.ticket});

  final Ticket ticket;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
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
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                const SizedBox(width: 12),
                StatusChip(status: ticket.status),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                PriorityBadge(priority: ticket.priority),
                _Meta(icon: Icons.category_outlined, label: ticket.category.label),
                if (ticket.scheduledDate != null)
                  _Meta(icon: Icons.event, label: _formatDate(ticket.scheduledDate!)),
              ],
            ),
            const SizedBox(height: 14),
            _InfoRow(icon: Icons.person_outline, label: 'Cliente', value: ticket.customerName ?? ticket.customerId),
            if (ticket.serviceId.isNotEmpty)
              _InfoRow(icon: Icons.router_outlined, label: 'Servicio', value: ticket.serviceId),
            if (ticket.description.isNotEmpty) ...<Widget>[
              const SizedBox(height: 12),
              Text('Descripción', style: theme.textTheme.labelLarge),
              const SizedBox(height: 4),
              Text(ticket.description, style: theme.textTheme.bodyLarge),
            ],
          ],
        ),
      ),
    );
  }

  static String _formatDate(DateTime date) {
    final l = date.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(l.day)}/${two(l.month)} ${two(l.hour)}:${two(l.minute)}';
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.icon, required this.label, required this.value});

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, size: 20, color: const Color(0xFF334155)),
          const SizedBox(width: 8),
          Text('$label: ',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: Color(0xFF334155))),
          Expanded(
            child: Text(value, style: const TextStyle(fontSize: 16, color: Color(0xFF020617))),
          ),
        ],
      ),
    );
  }
}

class _Meta extends StatelessWidget {
  const _Meta({required this.icon, required this.label});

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
          Text(label,
              style: const TextStyle(color: Color(0xFF1E293B), fontSize: 13, fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Color(0xFF020617)),
    );
  }
}

/// Three-way status switcher mapping field labels to v4 statuses:
/// Pendiente=abierto · En curso=en_progreso · Finalizada=resuelto.
class _StatusSwitcher extends StatelessWidget {
  const _StatusSwitcher({required this.current, required this.onChanged});

  final TicketStatus current;
  final ValueChanged<TicketStatus> onChanged;

  static const _options = <(TicketStatus, String, IconData)>[
    (TicketStatus.abierto, 'Pendiente', Icons.radio_button_unchecked),
    (TicketStatus.enProgreso, 'En curso', Icons.timelapse),
    (TicketStatus.resuelto, 'Finalizada', Icons.check_circle),
  ];

  @override
  Widget build(BuildContext context) {
    // Map any non-switchable status (esperando/cerrado/unknown) onto the closest
    // selectable one so the control always has a valid selection.
    final selected = _options.any((o) => o.$1 == current) ? current : TicketStatus.abierto;

    return SegmentedButton<TicketStatus>(
      showSelectedIcon: false,
      segments: _options
          .map((o) => ButtonSegment<TicketStatus>(
                value: o.$1,
                label: Text(o.$2, style: const TextStyle(fontWeight: FontWeight.w700)),
                icon: Icon(o.$3),
              ))
          .toList(growable: false),
      selected: <TicketStatus>{selected},
      onSelectionChanged: (set) {
        final next = set.first;
        // Compare against the SHOWN selection, not the raw status: a ticket in a
        // non-switchable state (esperando/cerrado) shows "Pendiente" selected, so
        // tapping "Pendiente" must be a no-op — never silently reopen it.
        if (next != selected) onChanged(next);
      },
      style: const ButtonStyle(
        visualDensity: VisualDensity.standard,
        textStyle: WidgetStatePropertyAll<TextStyle>(TextStyle(fontSize: 15)),
        padding: WidgetStatePropertyAll<EdgeInsetsGeometry>(
            EdgeInsets.symmetric(horizontal: 8, vertical: 14)),
      ),
    );
  }
}

class _CommentComposer extends StatefulWidget {
  const _CommentComposer({required this.onSend});

  final void Function(String body, bool isInternal) onSend;

  @override
  State<_CommentComposer> createState() => _CommentComposerState();
}

class _CommentComposerState extends State<_CommentComposer> {
  final _controller = TextEditingController();
  bool _isInternal = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _send() {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    widget.onSend(text, _isInternal);
    _controller.clear();
    FocusScope.of(context).unfocus();
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            TextField(
              controller: _controller,
              minLines: 1,
              maxLines: 4,
              textInputAction: TextInputAction.newline,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                hintText: 'Escribí un comentario…',
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                Expanded(
                  child: SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    value: _isInternal,
                    onChanged: (v) => setState(() => _isInternal = v),
                    title: Text(
                      _isInternal ? 'Nota interna' : 'Visible al cliente',
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                    ),
                    secondary: Icon(_isInternal ? Icons.lock_outline : Icons.visibility_outlined),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: _send,
                  icon: const Icon(Icons.send, size: 20),
                  label: const Text('Enviar'),
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _CommentTile extends StatelessWidget {
  const _CommentTile({super.key, required this.comment});

  final TicketComment comment;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                comment.isInternal ? Icons.lock_outline : Icons.visibility_outlined,
                size: 16,
                color: const Color(0xFF334155),
              ),
              const SizedBox(width: 6),
              Text(
                comment.isInternal ? 'Nota interna' : 'Visible al cliente',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
              ),
              const Spacer(),
              if (comment.pending) const _PendingBadge(),
            ],
          ),
          const SizedBox(height: 8),
          Text(comment.body, style: const TextStyle(fontSize: 16, color: Color(0xFF020617))),
          const SizedBox(height: 6),
          Text(
            <String?>[comment.authorName, _time(comment.createdAt)]
                .where((e) => e != null && e.isNotEmpty)
                .join(' · '),
            style: const TextStyle(fontSize: 13, color: Color(0xFF64748B)),
          ),
        ],
      ),
    );
  }

  static String _time(DateTime? d) {
    if (d == null) return '';
    final l = d.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(l.day)}/${two(l.month)} ${two(l.hour)}:${two(l.minute)}';
  }
}

class _PendingBadge extends StatelessWidget {
  const _PendingBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xFFF59E0B),
        borderRadius: BorderRadius.circular(6),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(Icons.schedule, size: 13, color: Color(0xFF1C1400)),
          SizedBox(width: 4),
          Text('Sin enviar',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF1C1400))),
        ],
      ),
    );
  }
}

class _DetailError extends StatelessWidget {
  const _DetailError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 24),
      children: <Widget>[
        const SizedBox(height: 80),
        const Icon(Icons.cloud_off, size: 64, color: Color(0xFFB91C1C)),
        const SizedBox(height: 16),
        Text(
          message,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: Color(0xFF1E293B)),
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
