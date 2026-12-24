/// Build-time configuration. The only inputs are `--dart-define`s; nothing
/// secret ships in the APK (Firebase client config is not secret).
///
/// Base URL per ledger X1 / ruling P3-1: one domain, the API under `/api`.
/// Every URL built from it appends to the base path, never replaces it.
abstract final class Env {
  static const apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'https://mudarris.online/api',
  );
  static const webBaseUrl = String.fromEnvironment(
    'WEB_BASE_URL',
    defaultValue: 'https://mudarris.online',
  );

  /// Which release this is (apps/tool/build_release.sh). A development build has
  /// neither: no version to show, and it never asks for a newer one.
  static const appVersion = String.fromEnvironment('APP_VERSION');
  static const appBuild = int.fromEnvironment('APP_BUILD');

  /// Firebase client options. All empty means push is disabled.
  static const fcmApiKey = String.fromEnvironment('FCM_API_KEY');
  static const fcmAppId = String.fromEnvironment('FCM_APP_ID');
  static const fcmProjectId = String.fromEnvironment('FCM_PROJECT_ID');
  static const fcmSenderId = String.fromEnvironment('FCM_SENDER_ID');

  /// Push is on only when every Firebase option was supplied at build time.
  static bool get pushConfigured =>
      fcmApiKey.isNotEmpty &&
      fcmAppId.isNotEmpty &&
      fcmProjectId.isNotEmpty &&
      fcmSenderId.isNotEmpty;

  /// The sync WebSocket: `wss://mudarris.online/api/sync/ws` by default.
  static Uri get wsUrl => wsUrlFor(apiBaseUrl);

  /// [base] with `https` → `wss` (`http` → `ws` for local dev) and
  /// `/sync/ws` appended after the base path.
  static Uri wsUrlFor(String base) {
    final uri = Uri.parse(base);
    return uri.replace(
      scheme: uri.scheme == 'https' ? 'wss' : 'ws',
      pathSegments: [
        ...uri.pathSegments.where((s) => s.isNotEmpty),
        'sync',
        'ws',
      ],
    );
  }

  /// Called at startup with `isRelease: kReleaseMode`. A release build that
  /// talks to a non-https API refuses to start.
  static void assertReleaseSafe({
    required bool isRelease,
    String apiBaseUrl = apiBaseUrl,
  }) {
    if (!isRelease) return;
    final uri = Uri.tryParse(apiBaseUrl);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      throw StateError('API_BASE_URL must be https in release');
    }
  }
}
