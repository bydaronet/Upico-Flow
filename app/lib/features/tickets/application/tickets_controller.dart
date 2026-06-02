import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/sync/sync_controller.dart';
import '../data/tickets_repository.dart';
import '../domain/ticket.dart';

final ticketsControllerProvider =
    AsyncNotifierProvider<TicketsController, List<Ticket>>(TicketsController.new);

/// Loads and refreshes the technician's OT list, offline-first: the cache is the
/// source of truth for the UI; the network refreshes it in the background.
class TicketsController extends AsyncNotifier<List<Ticket>> {
  @override
  Future<List<Ticket>> build() async {
    // When the outbox drains (sync finished), re-read the cache so optimistic
    // changes that got confirmed/cleared are reflected.
    ref.listen<SyncStatus>(syncControllerProvider, (prev, next) {
      if (prev?.pending != next.pending && !next.syncing) {
        _reloadFromCache();
      }
    });

    final cached = await _repo.cachedTickets();
    if (cached.isNotEmpty) {
      // Show cache immediately; refresh in the background.
      unawaited(_backgroundRefresh());
      return cached;
    }
    // Cold start with an empty cache: try the network, fall back to empty.
    try {
      return await _repo.refreshTickets();
    } catch (_) {
      return cached; // empty list; the UI shows the empty state
    }
  }

  TicketsRepository get _repo => ref.read(ticketsRepositoryProvider);

  Future<void> _backgroundRefresh() async {
    try {
      final fresh = await _repo.refreshTickets();
      state = AsyncData(fresh);
    } catch (_) {
      // Offline / upstream down: keep showing the cache silently.
    }
  }

  Future<void> _reloadFromCache() async {
    final cached = await _repo.cachedTickets();
    state = AsyncData(cached);
  }

  /// Pull-to-refresh: refresh from the network, keeping the cache visible if it
  /// fails (offline). Surfaces an error only when there's nothing cached.
  Future<void> refresh() async {
    try {
      final fresh = await _repo.refreshTickets();
      state = AsyncData(fresh);
    } catch (e) {
      final cached = await _repo.cachedTickets();
      if (cached.isEmpty) {
        state = AsyncError(e, StackTrace.current);
      } else {
        state = AsyncData(cached);
      }
    }
  }
}
