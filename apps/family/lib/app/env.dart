/// Build-time configuration. The only inputs are `--dart-define`s; nothing
/// secret ships in the APK (Firebase client config is not secret).
///
/// Base URL per ledger X1 / ruling P4-1: one domain, the API under `/api`.
/// Every URL built from it appends to the base path, never replaces it.
abstract final class Env {
  static const apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'https://mudarris.online/api',
  );

  /// A page of the website, which is on the API's own domain.
  static Uri page(String path) => Uri.parse(apiBaseUrl).resolve(path);

  /// Which release this is (apps/tool/build_release.sh). A development build has
  /// none, and never asks for a newer one.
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
