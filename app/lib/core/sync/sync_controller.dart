import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../connectivity/connectivity_provider.dart';
import 'outbox_dao.dart';
import 'sync_service.dart';

/// Snapshot of the outbox state for the UI: how many mutations are still queued,
/// whether a drain is in flight, and the last error (if any).
class SyncStatus {
  const SyncStatus({
    this.pending = 0,
    this.syncing = false,
    this.lastError,
    this.online = true,
  });

  final int pending;
  final bool syncing;
  final String? lastError;
  final bool online;

  bool get hasPending => pending > 0;

  SyncStatus copyWith({int? pending, bool? syncing, String? lastError, bool? online, bool clearError = false}) {
    return SyncStatus(
      pending: pending ?? this.pending,
      syncing: syncing ?? this.syncing,
      lastError: clearError ? null : (lastError ?? this.lastError),
      online: online ?? this.online,
    );
  }
}

final syncControllerProvider =
    NotifierProvider<SyncController, SyncStatus>(SyncController.new);

/// Orchestrates background sync. It auto-drains when connectivity returns and
/// exposes [syncNow] for manual triggers (pull-to-refresh, after a mutation).
class SyncController extends Notifier<SyncStatus> {
  @override
  SyncStatus build() {
    // Drain whenever the network reappears.
    ref.listen<AsyncValue<bool>>(connectivityProvider, (prev, next) {
      final online = next.valueOrNull ?? true;
      state = state.copyWith(online: online);
      if (online) {
        syncNow();
      }
    });
    _refreshCount();
    return const SyncStatus();
  }

  OutboxDao get _outbox => ref.read(outboxDaoProvider);
  SyncService get _service => ref.read(syncServiceProvider);

  Future<void> _refreshCount() async {
    final count = await _outbox.pendingCount();
    state = state.copyWith(pending: count);
  }

  /// Triggers a drain pass. Safe to call repeatedly; the service guards
  /// re-entrancy. After draining it refreshes the pending count so the UI badge
  /// updates.
  Future<void> syncNow() async {
    if (state.syncing) return;
    state = state.copyWith(syncing: true, clearError: true);
    try {
      final result = await _service.drain();
      final remaining = await _outbox.pendingCount();
      state = state.copyWith(
        syncing: false,
        pending: remaining,
        online: !result.stoppedOffline,
        lastError: result.failed > 0 && !result.stoppedOffline
            ? 'Algunas operaciones no se pudieron enviar'
            : null,
        clearError: result.failed == 0,
      );
    } catch (e) {
      state = state.copyWith(syncing: false, lastError: 'Error al sincronizar');
    }
  }

  /// Called by repositories right after they enqueue an item, to bump the badge
  /// immediately and attempt an opportunistic send.
  Future<void> notifyEnqueued() async {
    await _refreshCount();
    await syncNow();
  }
}
