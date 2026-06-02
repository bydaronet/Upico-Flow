import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Exposes the device connectivity as a stream of "is there any network?".
///
/// connectivity_plus only tells us about the *interface* (wifi/mobile/none),
/// not real reachability — but for an offline-first app that's the right signal
/// to kick the sync worker: when an interface appears we try to drain the
/// outbox, and the BFF call itself is the real reachability test.
final connectivityProvider = StreamProvider<bool>((ref) {
  final connectivity = Connectivity();
  return connectivity.onConnectivityChanged.map(_hasNetwork);
});

/// One-shot check used on startup / before a manual sync.
final isOnlineProvider = FutureProvider<bool>((ref) async {
  final result = await Connectivity().checkConnectivity();
  return _hasNetwork(result);
});

bool _hasNetwork(List<ConnectivityResult> results) {
  return results.any((r) => r != ConnectivityResult.none);
}
