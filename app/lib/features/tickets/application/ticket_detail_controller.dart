import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/sync/sync_controller.dart';
import '../data/tickets_repository.dart';
import '../domain/ticket.dart';

/// The detail screen's view of one OT: the ticket plus its comment thread,
/// served from the local cache and refreshed from the network.
final ticketDetailControllerProvider = AsyncNotifierProvider.family<
    TicketDetailController, TicketDetail, String>(TicketDetailController.new);

class TicketDetailController extends FamilyAsyncNotifier<TicketDetail, String> {
  @override
  Future<TicketDetail> build(String ticketId) async {
    _id = ticketId;
    ref.listen<SyncStatus>(syncControllerProvider, (prev, next) {
      if (prev?.pending != next.pending && !next.syncing) {
        _reloadFromCache();
      }
    });

    final cachedTicket = await _repo.cachedTicket(ticketId);
    if (cachedTicket != null) {
      unawaited(_backgroundRefresh());
      return TicketDetail(
        ticket: cachedTicket,
        comments: await _repo.cachedComments(ticketId),
      );
    }
    return _repo.refreshDetail(ticketId);
  }

  late String _id;
  TicketsRepository get _repo => ref.read(ticketsRepositoryProvider);
  SyncController get _sync => ref.read(syncControllerProvider.notifier);

  Future<void> _backgroundRefresh() async {
    try {
      final fresh = await _repo.refreshDetail(_id);
      state = AsyncData(fresh);
    } catch (_) {
      // Keep the cache on screen when offline.
    }
  }

  Future<void> _reloadFromCache() async {
    final ticket = await _repo.cachedTicket(_id);
    if (ticket == null) return;
    state = AsyncData(TicketDetail(
      ticket: ticket,
      comments: await _repo.cachedComments(_id),
    ));
  }

  Future<void> refresh() async {
    try {
      state = AsyncData(await _repo.refreshDetail(_id));
    } catch (_) {
      await _reloadFromCache();
    }
  }

  /// Changes the status optimistically and triggers a sync attempt.
  Future<void> changeStatus(TicketStatus status) async {
    await _repo.changeStatus(_id, status);
    await _reloadFromCache();
    unawaited(_sync.notifyEnqueued());
  }

  /// Adds a comment optimistically and triggers a sync attempt.
  Future<void> addComment({required String body, required bool isInternal}) async {
    await _repo.addComment(_id, body: body, isInternal: isInternal);
    await _reloadFromCache();
    unawaited(_sync.notifyEnqueued());
  }
}
