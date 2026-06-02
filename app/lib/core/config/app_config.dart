/// Compile-time configuration for the app.
///
/// The BFF base URL is injected at build/run time via `--dart-define`:
///
/// ```sh
/// flutter run --dart-define=BFF_BASE_URL=http://10.0.2.2:8080
/// ```
///
/// Defaults to `http://10.0.2.2:8080`, which is how the Android emulator
/// reaches `localhost` on the host machine. On the iOS simulator, desktop, or
/// web, use `http://localhost:8080` (pass it explicitly via `--dart-define`).
class AppConfig {
  const AppConfig._();

  /// Base URL of the BFF (no trailing slash, no `/v1` prefix).
  static const String bffBaseUrl = String.fromEnvironment(
    'BFF_BASE_URL',
    defaultValue: 'http://10.0.2.2:8080',
  );

  /// API version prefix used by every BFF route.
  static const String apiPrefix = '/v1';

  /// Convenience: fully-qualified base for versioned endpoints.
  static String get apiBaseUrl => '$bffBaseUrl$apiPrefix';
}
