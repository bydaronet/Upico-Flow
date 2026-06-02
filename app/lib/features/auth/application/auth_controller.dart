import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/dio_client.dart';
import '../../../core/storage/token_storage.dart';
import '../data/auth_repository.dart';
import '../domain/models.dart';

/// Auth state for the router/UI: `unknown` while loading tokens on boot,
/// then `authenticated(user)` or `unauthenticated`.
sealed class AuthState {
  const AuthState();
}

/// Boot-time / token-loading state. The router shows a splash while in this state.
class AuthUnknown extends AuthState {
  const AuthUnknown();
}

class AuthAuthenticated extends AuthState {
  const AuthAuthenticated(this.user);
  final AppUser? user;
}

class AuthUnauthenticated extends AuthState {
  const AuthUnauthenticated();
}

final authControllerProvider =
    NotifierProvider<AuthController, AuthState>(AuthController.new);

class AuthController extends Notifier<AuthState> {
  @override
  AuthState build() {
    // React to forced logout signalled by the dio interceptor (refresh failed).
    ref.listen<bool>(forcedLogoutProvider, (previous, next) {
      if (next == true) {
        _onForcedLogout();
      }
    });

    // Kick off token loading; until it resolves we stay in `unknown`.
    _loadFromStorage();
    return const AuthUnknown();
  }

  TokenStorage get _storage => ref.read(tokenStorageProvider);
  AuthRepository get _repo => ref.read(authRepositoryProvider);

  Future<void> _loadFromStorage() async {
    final hasTokens = await _storage.hasTokens();
    if (hasTokens) {
      // Sprint 0: trust the stored access token; the interceptor will refresh
      // or force logout if it turns out to be invalid on the first call.
      // We have no persisted user yet, so authenticate without a profile.
      state = const AuthAuthenticated(null);
    } else {
      state = const AuthUnauthenticated();
    }
  }

  /// Logs in and, on success, moves to the authenticated state.
  /// Rethrows [AuthException] so the login screen can show the error.
  Future<void> login({
    required String email,
    required String password,
    required String tenantId,
  }) async {
    final user = await _repo.login(
      email: email,
      password: password,
      tenantId: tenantId,
    );
    state = AuthAuthenticated(user);
  }

  /// Explicit logout from the UI: clears tokens and returns to login.
  Future<void> logout() async {
    await _repo.logout();
    // Reset the forced-logout latch so a future session can use it again.
    ref.read(forcedLogoutProvider.notifier).state = false;
    state = const AuthUnauthenticated();
  }

  void _onForcedLogout() {
    // Tokens are already cleared by the interceptor.
    if (state is! AuthUnauthenticated) {
      state = const AuthUnauthenticated();
    }
  }
}
