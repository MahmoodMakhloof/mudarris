/// Supplies the credential [ApiClient] attaches to authenticated requests.
///
/// Staff: [accessToken] is the in-memory JWT (sent as `Authorization: Bearer`), and
/// [refreshAfter401] rotates the refresh token and returns the new access token, or
/// `null` when the session is gone (the caller then sees the original `401`).
/// Implementations must make [refreshAfter401] single-flight and persist the rotated
/// refresh token before returning the new access token (see `StaffTokenManager`).
///
/// Family: [accessToken] is the device token (sent as `Authorization: Family`);
/// [refreshAfter401] is never called for family requests.
abstract class TokenProvider {
  Future<String?> accessToken();
  Future<String?> refreshAfter401();
}
