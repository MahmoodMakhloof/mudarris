/// Wire models of `/auth/*` (apps/api/src/auth). Parsing throws [FormatException]
/// on a missing or mistyped field.
library;

String _str(Map<String, Object?> j, String key) {
  final v = j[key];
  if (v is String) return v;
  throw FormatException('auth: "$key" must be a string');
}

Map<String, Object?> _obj(Map<String, Object?> j, String key) {
  final v = j[key];
  if (v is Map<String, Object?>) return v;
  throw FormatException('auth: "$key" must be an object');
}

/// An access token (15 min, memory only) and a rotating refresh token (60 days, secure storage).
class TokenPair {
  const TokenPair({required this.accessToken, required this.refreshToken});

  factory TokenPair.fromJson(Map<String, Object?> j) => TokenPair(
    accessToken: _str(j, 'accessToken'),
    refreshToken: _str(j, 'refreshToken'),
  );

  final String accessToken;
  final String refreshToken;

  /// Never prints the tokens.
  @override
  String toString() => 'TokenPair(***)';
}

class StaffUser {
  const StaffUser({
    required this.id,
    required this.email,
    required this.displayName,
  });

  factory StaffUser.fromJson(Map<String, Object?> j) => StaffUser(
    id: _str(j, 'id'),
    email: _str(j, 'email'),
    displayName: _str(j, 'displayName'),
  );

  final String id;
  final String email;
  final String displayName;
}

class TenantRef {
  const TenantRef({required this.id, required this.displayName});

  factory TenantRef.fromJson(Map<String, Object?> j) =>
      TenantRef(id: _str(j, 'id'), displayName: _str(j, 'displayName'));

  final String id;
  final String displayName;
}

/// The answer of `POST /auth/login` and `POST /auth/signup`.
class StaffSession {
  const StaffSession({
    required this.tokens,
    required this.user,
    required this.tenant,
    required this.mustChangePassword,
  });

  /// `mustChangePassword` is absent from the signup answer: absent means `false`.
  factory StaffSession.fromJson(Map<String, Object?> j) {
    final must = j['mustChangePassword'];
    if (must != null && must is! bool) {
      throw const FormatException(
        'auth: "mustChangePassword" must be a boolean',
      );
    }
    return StaffSession(
      tokens: TokenPair.fromJson(j),
      user: StaffUser.fromJson(_obj(j, 'user')),
      tenant: TenantRef.fromJson(_obj(j, 'tenant')),
      mustChangePassword: must == true,
    );
  }

  final TokenPair tokens;
  final StaffUser user;
  final TenantRef tenant;
  final bool mustChangePassword;
}

/// `GET /auth/me`: `{sub, tid, role, perms}`. Role and perms are read from the DB on
/// every request, so they are fresher than the JWT.
class Claims {
  const Claims({
    required this.userId,
    required this.tenantId,
    required this.role,
    required this.perms,
  });

  factory Claims.fromJson(Map<String, Object?> j) {
    final perms = j['perms'];
    if (perms is! List || perms.any((p) => p is! String)) {
      throw const FormatException('auth: "perms" must be a list of strings');
    }
    return Claims(
      userId: _str(j, 'sub'),
      tenantId: _str(j, 'tid'),
      role: _str(j, 'role'),
      perms: List<String>.unmodifiable(perms.cast<String>()),
    );
  }

  final String userId;
  final String tenantId;
  final String role;
  final List<String> perms;
}

/// The only permission check in the apps. Names are exactly those of
/// `apps/api/src/permissions/permission.enum.ts`; the owner has every permission.
class PermissionSet {
  PermissionSet._(this.role, Set<String> perms) : _perms = perms;

  factory PermissionSet.fromClaims(Claims c) =>
      PermissionSet._(c.role, c.perms.toSet());

  final String role;
  final Set<String> _perms;

  bool get isOwner => role == 'owner';

  bool has(String perm) => isOwner || _perms.contains(perm);
}
