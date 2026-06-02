import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/tickets_repository.dart';
import '../domain/ticket.dart';

final ticketsControllerProvider =
    AsyncNotifierProvider<TicketsController, List<Ticket>>(TicketsController.new);

/// Loads and refreshes the technician's OT list.
class TicketsController extends AsyncNotifier<List<Ticket>> {
  @override
  Future<List<Ticket>> build() async {
    return _fetch();
  }

  TicketsRepository get _repo => ref.read(ticketsRepositoryProvider);

  Future<List<Ticket>> _fetch() {
    return _repo.getTickets();
  }

  /// Pull-to-refresh: re-fetches without flashing a full-screen spinner.
  ///
  /// Keeps the current list visible (via [AsyncValue.guard] on the value) while
  /// the request runs, so [RefreshIndicator] owns the spinner.
  Future<void> refresh() async {
    state = await AsyncValue.guard(_fetch);
  }
}
