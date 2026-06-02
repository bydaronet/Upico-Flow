import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import '../../../core/geo/geo_tracker.dart';
import '../../../core/sync/sync_controller.dart';
import '../data/jornada_repository.dart';
import '../domain/jornada.dart';

/// UI state for the jornada bar: the current shift (if open), whether geo is
/// actively tracking, and any transient error/permission note.
class JornadaState {
  const JornadaState({
    this.jornada,
    this.tracking = false,
    this.busy = false,
    this.geoNote,
    this.error,
    this.pendingPings = 0,
  });

  final Jornada? jornada;
  final bool tracking;
  final bool busy;
  final String? geoNote; // e.g. "permiso de ubicación denegado"
  final String? error;
  final int pendingPings;

  bool get isOpen => jornada?.isOpen ?? false;

  JornadaState copyWith({
    Jornada? jornada,
    bool clearJornada = false,
    bool? tracking,
    bool? busy,
    String? geoNote,
    bool clearGeoNote = false,
    String? error,
    bool clearError = false,
    int? pendingPings,
  }) {
    return JornadaState(
      jornada: clearJornada ? null : (jornada ?? this.jornada),
      tracking: tracking ?? this.tracking,
      busy: busy ?? this.busy,
      geoNote: clearGeoNote ? null : (geoNote ?? this.geoNote),
      error: clearError ? null : (error ?? this.error),
      pendingPings: pendingPings ?? this.pendingPings,
    );
  }
}

final jornadaControllerProvider =
    NotifierProvider<JornadaController, JornadaState>(JornadaController.new);

class JornadaController extends Notifier<JornadaState> {
  final GeoTracker _tracker = GeoTracker();

  @override
  JornadaState build() {
    ref.onDispose(() => _tracker.stop());
    _init();
    return const JornadaState();
  }

  JornadaRepository get _repo => ref.read(jornadaRepositoryProvider);
  SyncController get _sync => ref.read(syncControllerProvider.notifier);

  Future<void> _init() async {
    // Show any locally-known open shift immediately, then reconcile with server.
    final local = await _repo.localCurrent();
    if (local != null) {
      state = state.copyWith(jornada: local);
      await _resumeTrackingIfOpen(local);
    }
    try {
      final remote = await _repo.fetchCurrent();
      if (remote != null && remote.isOpen) {
        state = state.copyWith(jornada: remote);
        await _resumeTrackingIfOpen(remote);
      } else if (remote == null && local == null) {
        state = state.copyWith(clearJornada: true);
      }
    } catch (_) {
      // Offline: keep whatever we had locally.
    }
  }

  /// Opens a shift after the technician consented. Requires connectivity.
  Future<void> open() async {
    state = state.copyWith(busy: true, clearError: true);
    try {
      final j = await _repo.open(consent: true);
      state = state.copyWith(jornada: j, busy: false);
      await _startTracking(j.id);
    } on JornadaException catch (e) {
      state = state.copyWith(busy: false, error: e.message);
    }
  }

  /// Closes the current shift and stops all tracking.
  Future<void> close() async {
    final current = state.jornada;
    if (current == null) return;
    state = state.copyWith(busy: true, clearError: true);
    await _tracker.stop();
    try {
      final j = await _repo.close(current.id);
      state = state.copyWith(jornada: j, tracking: false, busy: false, pendingPings: 0);
      // Flush any pings still queued from the shift.
      unawaited(_sync.syncNow());
    } on JornadaException catch (e) {
      // Closing failed (offline): keep the shift open locally and resume geo.
      state = state.copyWith(busy: false, error: e.message);
      await _startTracking(current.id);
    }
  }

  Future<void> _resumeTrackingIfOpen(Jornada j) async {
    if (j.isOpen && !_tracker.isTracking) {
      await _startTracking(j.id);
    }
  }

  Future<void> _startTracking(String jornadaId) async {
    final result = await _tracker.start((pos) => unawaited(_onPosition(jornadaId, pos)));
    switch (result) {
      case GeoStartResult.started:
        state = state.copyWith(tracking: true, clearGeoNote: true);
      case GeoStartResult.serviceDisabled:
        state = state.copyWith(tracking: false, geoNote: 'Activá la ubicación del dispositivo para registrar la ruta.');
      case GeoStartResult.denied:
        state = state.copyWith(tracking: false, geoNote: 'Permiso de ubicación denegado; la jornada sigue abierta sin geo.');
      case GeoStartResult.deniedForever:
        state = state.copyWith(tracking: false, geoNote: 'Permiso de ubicación bloqueado; habilitalo en Ajustes.');
    }
  }

  Future<void> _onPosition(String jornadaId, Position pos) async {
    // A position that arrives after the shift closed (or switched) must not be
    // recorded against a stale jornada — geo lives only in the OPEN shift.
    final current = state.jornada;
    if (current == null || !current.isOpen || current.id != jornadaId) {
      return;
    }
    await _repo.enqueueGeoPing(
      jornadaId: jornadaId,
      lat: pos.latitude,
      lng: pos.longitude,
      accuracy: pos.accuracy,
      capturedAt: pos.timestamp,
    );
    final pending = await _repo.pendingPingCount(jornadaId);
    state = state.copyWith(pendingPings: pending);
    unawaited(_sync.notifyEnqueued());
  }
}
