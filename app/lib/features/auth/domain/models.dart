/// Domain models for authentication. All JSON (de)serialization is hand-written
/// — no codegen (`json_serializable`/`freezed`) is used anywhere in this app.
library;

/// The JWT pair issued by the BFF.
///
/// `refreshToken` is opaque (rotative) per the contract. On `/v1/auth/refresh`
/// the response omits the `user` object, so refresh parsing only needs tokens.
class AuthTokens {
  const AuthTokens({
    required this.tokenType,
    required this.accessToken,
    required this.refreshToken,
    required this.expiresIn,
  });

  final String tokenType;
  final String accessToken;
  final String refreshToken;

  /// Access-token lifetime in seconds (e.g. 900).
  final int expiresIn;

  factory AuthTokens.fromJson(Map<String, dynamic> json) {
    return AuthTokens(
      tokenType: (json['tokenType'] as String?) ?? 'Bearer',
      accessToken: json['accessToken'] as String,
      refreshToken: json['refreshToken'] as String,
      expiresIn: (json['expiresIn'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'tokenType': tokenType,
        'accessToken': accessToken,
        'refreshToken': refreshToken,
        'expiresIn': expiresIn,
      };
}

/// The authenticated technician, as returned by the login response.
class AppUser {
  const AppUser({
    required this.id,
    required this.name,
    required this.email,
    required this.tenantId,
  });

  final String id;
  final String name;
  final String email;
  final String tenantId;

  factory AppUser.fromJson(Map<String, dynamic> json) {
    return AppUser(
      id: json['id'] as String,
      name: (json['name'] as String?) ?? '',
      email: (json['email'] as String?) ?? '',
      tenantId: (json['tenantId'] as String?) ?? '',
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'email': email,
        'tenantId': tenantId,
      };
}

/// Full login response: the token pair plus the user.
class LoginResult {
  const LoginResult({required this.tokens, required this.user});

  final AuthTokens tokens;
  final AppUser user;

  factory LoginResult.fromJson(Map<String, dynamic> json) {
    return LoginResult(
      tokens: AuthTokens.fromJson(json),
      user: AppUser.fromJson(json['user'] as Map<String, dynamic>),
    );
  }
}
