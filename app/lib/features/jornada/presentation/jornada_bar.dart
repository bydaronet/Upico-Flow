import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/jornada_controller.dart';

/// A control strip for the work shift, shown atop "Mis OTs". Open requires an
/// explicit consent dialog (geo runs only during an open, consented shift).
class JornadaBar extends ConsumerWidget {
  const JornadaBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(jornadaControllerProvider);
    final notifier = ref.read(jornadaControllerProvider.notifier);

    // Surface errors as a snackbar without rebuilding into an error widget.
    ref.listen<JornadaState>(jornadaControllerProvider, (prev, next) {
      if (next.error != null && next.error != prev?.error) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(next.error!)));
      }
    });

    final open = state.isOpen;
    final bg = open ? const Color(0xFF15803D) : const Color(0xFF1E293B);

    return Material(
      color: bg,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(open ? Icons.work_history : Icons.work_off_outlined,
                    color: Colors.white, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    open
                        ? 'Jornada abierta · ${_since(state)}'
                        : 'Jornada cerrada',
                    style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800),
                  ),
                ),
                if (state.busy)
                  const SizedBox(
                    width: 20, height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
                  )
                else if (open)
                  TextButton(
                    onPressed: () => notifier.close(),
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.white,
                      backgroundColor: const Color(0x33FFFFFF),
                      minimumSize: const Size(0, 44),
                    ),
                    child: const Text('Cerrar', style: TextStyle(fontWeight: FontWeight.w800)),
                  )
                else
                  TextButton(
                    onPressed: () => _confirmAndOpen(context, notifier),
                    style: TextButton.styleFrom(
                      foregroundColor: const Color(0xFF020617),
                      backgroundColor: Colors.white,
                      minimumSize: const Size(0, 44),
                    ),
                    child: const Text('Abrir jornada', style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
              ],
            ),
            if (open) _geoLine(state),
          ],
        ),
      ),
    );
  }

  Widget _geoLine(JornadaState state) {
    final IconData icon;
    final String text;
    if (state.tracking) {
      icon = Icons.my_location;
      text = state.pendingPings > 0
          ? 'Ubicación activa · ${state.pendingPings} sin enviar'
          : 'Ubicación activa';
    } else {
      icon = Icons.location_disabled;
      text = state.geoNote ?? 'Ubicación inactiva';
    }
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: <Widget>[
          Icon(icon, color: Colors.white70, size: 16),
          const SizedBox(width: 6),
          Expanded(
            child: Text(text, style: const TextStyle(color: Colors.white70, fontSize: 13, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }

  static String _since(JornadaState state) {
    final t = state.jornada?.startedAt.toLocal();
    if (t == null) return '';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.hour)}:${two(t.minute)}';
  }

  Future<void> _confirmAndOpen(BuildContext context, JornadaController notifier) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Abrir jornada'),
        content: const Text(
          'Al abrir la jornada, la app registrará tu ubicación mientras dure el turno, '
          'para asociarla a las visitas. Solo se registra con la jornada abierta y se '
          'detiene al cerrarla.\n\n¿Aceptás el registro de ubicación durante la jornada?',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Acepto'),
          ),
        ],
      ),
    );
    if (accepted == true) {
      await notifier.open();
    }
  }
}
