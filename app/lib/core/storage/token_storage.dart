import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Provides the singleton [TokenStorage] used across the app.
final tokenStorageProvider = Provider<TokenStorage>((ref) {
  return const TokenStorage();
});

/// Thin wrapper over [FlutterSecureStorage] for the JWT pair.
///
/// Keys are intentionally simple strings (`access_token`, `refresh_token`) as
/// required by the contract. The mobile app never sees the v4 cookie — it only
/// stores the BFF-issued tokens.
class TokenStorage {
  const TokenStorage({
    FlutterSecureStorage storage = const FlutterSecureStorage(
      aOptions: AndroidOptions(encryptedSharedPreferences: true),
    ),
  }) : _storage = storage;

  final FlutterSecureStorage _storage;

  static const String _kAccess = 'access_token';
  static const String _kRefresh = 'refresh_token';

  Future<String?> readAccessToken() => _storage.read(key: _kAccess);

  Future<String?> readRefreshToken() => _storage.read(key: _kRefresh);

  /// Writes both tokens atomically (best-effort; secure storage is per-key).
  Future<void> writeTokens({
    required String accessToken,
    required String refreshToken,
  }) async {
    await _storage.write(key: _kAccess, value: accessToken);
    await _storage.write(key: _kRefresh, value: refreshToken);
  }

  Future<void> clear() async {
    await _storage.delete(key: _kAccess);
    await _storage.delete(key: _kRefresh);
  }

  /// True when an access token is present (used on boot to decide auth state).
  Future<bool> hasTokens() async {
    final access = await readAccessToken();
    return access != null && access.isNotEmpty;
  }
}
