import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/app_config.dart';
import '../storage/token_storage.dart';

/// Auth endpoints that must NOT carry a bearer token and must NOT trigger the
/// refresh-on-401 flow (otherwise we'd loop).
const String _loginPath = '/auth/login';
const String _refreshPath = '/auth/refresh';

bool _isAuthPath(String path) {
  return path.endsWith(_loginPath) || path.endsWith(_refreshPath);
}

/// Signalled by the [AuthInterceptor] when token refresh definitively fails.
///
/// The auth controller listens to this provider's state and, when it flips to
/// `true`, clears tokens and moves the app to the unauthenticated state. Using a
/// provider (instead of a direct controller reference) keeps the network layer
/// free of a hard dependency on the auth feature, avoiding an import cycle.
final forcedLogoutProvider = StateProvider<bool>((ref) => false);

/// Provides the configured [Dio] instance with the [AuthInterceptor] attached.
final dioProvider = Provider<Dio>((ref) {
  final storage = ref.watch(tokenStorageProvider);

  final dio = Dio(
    BaseOptions(
      baseUrl: AppConfig.apiBaseUrl,
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 20),
      sendTimeout: const Duration(seconds: 20),
      contentType: Headers.jsonContentType,
      responseType: ResponseType.json,
      // Default semantics: only 2xx is success. Every non-2xx (incl. 401)
      // throws a DioException and routes through AuthInterceptor.onError and
      // the repositories' DioException handling. This is what makes the
      // refresh-on-401 flow fire.
      validateStatus: (status) => status != null && status >= 200 && status < 300,
    ),
  );

  dio.interceptors.add(
    AuthInterceptor(
      dio: dio,
      storage: storage,
      onForcedLogout: () {
        // Guarded: only flip once.
        if (ref.read(forcedLogoutProvider) == false) {
          ref.read(forcedLogoutProvider.notifier).state = true;
        }
      },
    ),
  );

  return dio;
});

/// Attaches the bearer token, and transparently refreshes it on a single 401.
///
/// Single-flight: concurrent 401s share one in-flight refresh via [_refreshing].
class AuthInterceptor extends Interceptor {
  AuthInterceptor({
    required Dio dio,
    required TokenStorage storage,
    required void Function() onForcedLogout,
  })  : _dio = dio,
        _storage = storage,
        _onForcedLogout = onForcedLogout;

  final Dio _dio;
  final TokenStorage _storage;
  final void Function() _onForcedLogout;

  /// Marks a request that has already been retried after a refresh, so a second
  /// 401 on the same request does not loop.
  static const String _retriedKey = 'x-upico-retried';

  /// Single-flight guard: the currently in-flight refresh, if any. Concurrent
  /// 401s await the same future instead of each firing their own refresh.
  Future<bool>? _refreshing;

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    if (!_isAuthPath(options.path)) {
      final access = await _storage.readAccessToken();
      if (access != null && access.isNotEmpty) {
        options.headers['Authorization'] = 'Bearer $access';
      }
    }
    handler.next(options);
  }

  @override
  Future<void> onError(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    final response = err.response;
    final request = err.requestOptions;

    final is401 = response?.statusCode == 401;
    final isAuthEndpoint = _isAuthPath(request.path);
    final alreadyRetried = request.extra[_retriedKey] == true;

    if (!is401 || isAuthEndpoint || alreadyRetried) {
      handler.next(err);
      return;
    }

    // Attempt a single-flight refresh.
    final refreshed = await _refreshTokens();
    if (!refreshed) {
      // Refresh failed → clear tokens and force logout.
      await _storage.clear();
      _onForcedLogout();
      handler.next(err);
      return;
    }

    // Retry the original request once with the new access token.
    try {
      final newAccess = await _storage.readAccessToken();
      final retryOptions = Options(
        method: request.method,
        headers: Map<String, dynamic>.from(request.headers)
          ..['Authorization'] = 'Bearer $newAccess',
        responseType: request.responseType,
        contentType: request.contentType,
        sendTimeout: request.sendTimeout,
        receiveTimeout: request.receiveTimeout,
        extra: <String, dynamic>{...request.extra, _retriedKey: true},
        validateStatus: request.validateStatus,
      );

      final retried = await _dio.request<dynamic>(
        request.path,
        data: request.data,
        queryParameters: request.queryParameters,
        cancelToken: request.cancelToken,
        options: retryOptions,
      );
      handler.resolve(retried);
    } on DioException catch (retryErr) {
      handler.next(retryErr);
    }
  }

  /// Refreshes the token pair, sharing a single in-flight call across callers.
  Future<bool> _refreshTokens() {
    return _refreshing ??= _performRefresh().whenComplete(() {
      _refreshing = null;
    });
  }

  Future<bool> _performRefresh() async {
    final refreshToken = await _storage.readRefreshToken();
    if (refreshToken == null || refreshToken.isEmpty) {
      return false;
    }

    try {
      // Bare Dio call so this request skips the auth header / 401 handling.
      final resp = await _dio.post<Map<String, dynamic>>(
        _refreshPath,
        data: <String, dynamic>{'refreshToken': refreshToken},
        options: Options(
          extra: <String, dynamic>{_retriedKey: true},
        ),
      );

      if (resp.statusCode != 200 || resp.data == null) {
        return false;
      }

      final data = resp.data!;
      final newAccess = data['accessToken'] as String?;
      final newRefresh = data['refreshToken'] as String?;
      if (newAccess == null || newRefresh == null) {
        return false;
      }

      await _storage.writeTokens(
        accessToken: newAccess,
        refreshToken: newRefresh,
      );
      return true;
    } on DioException {
      return false;
    }
  }
}
