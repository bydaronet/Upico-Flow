import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/sync/sync_controller.dart';

/// A thin status strip that surfaces the offline-first engine's state to the
/// technician: how many changes are still queued, whether we're offline, and a
/// quick "sync now" affordance. Renders nothing when everything is synced and
/// online (no chrome when there's nothing to say).
class SyncBanner extends ConsumerWidget {
  const SyncBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(syncControllerProvider);

    if (sync.online && !sync.hasPending && sync.lastError == null) {
      return const SizedBox.shrink();
    }

    final (bg, fg, icon, text) = _appearance(sync);

    return Material(
      color: bg,
      child: InkWell(
        onTap: sync.syncing
            ? null
            : () => ref.read(syncControllerProvider.notifier).syncNow(),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: <Widget>[
              if (sync.syncing)
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2.5, color: fg),
                )
              else
                Icon(icon, size: 20, color: fg),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  text,
                  style: TextStyle(color: fg, fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
              if (!sync.syncing && (sync.hasPending || !sync.online))
                Text(
                  'Sincronizar',
                  style: TextStyle(
                    color: fg,
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    decoration: TextDecoration.underline,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  (Color, Color, IconData, String) _appearance(SyncStatus sync) {
    if (!sync.online) {
      final n = sync.pending;
      return (
        const Color(0xFF1E293B), // slate
        Colors.white,
        Icons.cloud_off,
        n > 0
            ? 'Sin conexión · $n cambio${n == 1 ? '' : 's'} sin enviar'
            : 'Sin conexión · trabajando offline',
      );
    }
    if (sync.syncing) {
      return (const Color(0xFF0369A1), Colors.white, Icons.sync, 'Sincronizando…');
    }
    if (sync.hasPending) {
      final n = sync.pending;
      return (
        const Color(0xFFF59E0B), // amber
        const Color(0xFF1C1400),
        Icons.upload_file,
        '$n cambio${n == 1 ? '' : 's'} sin enviar',
      );
    }
    // lastError != null
    return (
      const Color(0xFFB91C1C),
      Colors.white,
      Icons.error_outline,
      sync.lastError ?? 'Error al sincronizar',
    );
  }
}
