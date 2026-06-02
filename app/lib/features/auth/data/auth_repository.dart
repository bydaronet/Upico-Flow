import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/dio_client.dart';
import '../../../core/storage/token_storage.dart';
import '../domain/models.dart';

/// Raised on a known, user-presentable auth failure (mapped from the BFF's
/// `{ "error": { "code", "message" } }` envelope).
class AuthException implements Exception {
  const AuthException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'AuthException($code): $message';
}

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  return AuthRepository(
    dio: ref.watch(dioProvider),
    storage: ref.watch(tokenStorageProvider),
  );
});

/// Talks to the BFF auth endpoints. The mobile app only ever holds JWTs; the
/// transparent re-login to v4 happens inside the BFF and is invisible here.
class AuthRepository {
  AuthRepository({required Dio dio, required TokenStorage storage})
      : _dio = dio,
        _storage = storage;

  final Dio _dio;
  final TokenStorage _storage;

  /// `POST /v1/auth/login` → stores the token pair and returns the user.
  Future<AppUser> login({
    required String email,
    required String password,
    required String tenantId,
  }) async {
    try {
      final resp = await _dio.post<Map<String, dynamic>>(
        '/auth/login',
        data: <String, dynamic>{
          'email': email,
          'password': password,
          'tenantId': tenantId,
        },
      );

      final status = resp.statusCode ?? 0;
      if (status != 200 || resp.data == null) {
        throw _mapError(status, resp.data);
      }

      final result = LoginResult.fromJson(resp.data!);
      await _storage.writeTokens(
        accessToken: result.tokens.accessToken,
        refreshToken: result.tokens.refreshToken,
      );
      return result.user;
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

  /// `POST /v1/auth/refresh` → rotates and stores the token pair. Mostly handled
  /// by the interceptor, but exposed for completeness / manual flows.
  Future<AuthTokens> refresh() async {
    final refreshToken = await _storage.readRefreshToken();
    if (refreshToken == null || refreshToken.isEmpty) {
      throw const AuthException('invalid_refresh', 'No hay sesión guardada.');
    }
    try {
      final resp = await _dio.post<Map<String, dynamic>>(
        '/auth/refresh',
        data: <String, dynamic>{'refreshToken': refreshToken},
      );
      final status = resp.statusCode ?? 0;
      if (status != 200 || resp.data == null) {
        throw _mapError(status, resp.data);
      }
      final tokens = AuthTokens.fromJson(resp.data!);
      await _storage.writeTokens(
        accessToken: tokens.accessToken,
        refreshToken: tokens.refreshToken,
      );
      return tokens;
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

  /// Clears the stored token pair. (The BFF revokes on its side via refresh
  /// rotation; Sprint 0 has no explicit server-side logout endpoint.)
  Future<void> logout() => _storage.clear();

  AuthException _mapDioException(DioException e) {
    final resp = e.response;
    if (resp != null) {
      return _mapError(resp.statusCode ?? 0, resp.data);
    }
    // Network-level failure (timeout, no connection, DNS, etc.).
    return const AuthException(
      'network_error',
      'No se pudo conectar con el servidor. Revisá tu conexión.',
    );
  }

  AuthException _mapError(int status, Object? data) {
    // Prefer the structured error envelope if present.
    if (data is Map<String, dynamic>) {
      final error = data['error'];
      if (error is Map<String, dynamic>) {
        final code = (error['code'] as String?) ?? 'unknown';
        final message = (error['message'] as String?) ?? _defaultMessage(status);
        return AuthException(code, _friendly(code, message));
      }
    }
    return AuthException(_codeForStatus(status), _defaultMessage(status));
  }

  String _codeForStatus(int status) {
    switch (status) {
      case 400:
        return 'invalid_request';
      case 401:
        return 'invalid_credentials';
      case 502:
        return 'upstream_unavailable';
      default:
        return 'unknown';
    }
  }

  String _defaultMessage(int status) {
    switch (status) {
      case 400:
        return 'Datos inválidos. Revisá los campos.';
      case 401:
        return 'Email, clave o tenant incorrectos.';
      case 502:
        return 'El sistema UPICO no está disponible. Probá de nuevo.';
      default:
        return 'Ocurrió un error inesperado.';
    }
  }

  /// Turns known machine codes into clearer Spanish copy for technicians.
  String _friendly(String code, String fallback) {
    switch (code) {
      case 'invalid_credentials':
        return 'Email, clave o tenant incorrectos.';
      case 'upstream_unavailable':
        return 'El sistema UPICO no está disponible. Probá de nuevo.';
      case 'invalid_request':
        return 'Datos inválidos. Revisá los campos.';
      case 'invalid_refresh':
        return 'Tu sesión expiró. Iniciá sesión de nuevo.';
      default:
        return fallback;
    }
  }
}
