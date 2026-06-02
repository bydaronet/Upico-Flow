import 'dart:async';

import 'package:geolocator/geolocator.dart';

/// Result of trying to start location tracking.
enum GeoStartResult { started, serviceDisabled, denied, deniedForever }

/// Owns the location stream that runs ONLY while a jornada is open (CLAUDE.md
/// rule 6). Nothing here runs outside an open shift: [start] is called when a
/// jornada opens and [stop] when it closes (or the app tears down).
class GeoTracker {
  StreamSubscription<Position>? _sub;

  bool get isTracking => _sub != null;

  /// Ensures permission + service, then streams positions to [onPosition].
  /// Returns why it couldn't start, if it couldn't.
  Future<GeoStartResult> start(void Function(Position) onPosition) async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      return GeoStartResult.serviceDisabled;
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.deniedForever) {
      return GeoStartResult.deniedForever;
    }
    if (permission == LocationPermission.denied) {
      return GeoStartResult.denied;
    }

    await stop();
    _sub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        // Only emit after the technician has moved ~25m — keeps the outbox and
        // battery sane while still tracing the route during the shift.
        distanceFilter: 25,
      ),
    ).listen(onPosition);
    return GeoStartResult.started;
  }

  /// Stops the stream. Idempotent.
  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
  }
}
