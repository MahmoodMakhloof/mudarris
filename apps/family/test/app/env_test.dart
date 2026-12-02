// Env: --dart-define inputs only (Global Constraints), base URL per ruling P4-1:
// https://mudarris.online/api. No WEB_BASE_URL in the family app.
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_family/app/env.dart';

void main() {
  test('defaults (no --dart-define): X1 base URL, push disabled', () {
    expect(Env.apiBaseUrl, 'https://mudarris.online/api');
    expect(Env.fcmApiKey, isEmpty);
    expect(Env.fcmAppId, isEmpty);
    expect(Env.fcmProjectId, isEmpty);
    expect(Env.fcmSenderId, isEmpty);
    expect(Env.pushConfigured, isFalse);
  });

  test('assertReleaseSafe throws in release when the API is not https', () {
    expect(
      () => Env.assertReleaseSafe(isRelease: true, apiBaseUrl: 'http://x'),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          'API_BASE_URL must be https in release',
        ),
      ),
    );
    expect(
      () => Env.assertReleaseSafe(isRelease: true, apiBaseUrl: 'not a url'),
      throwsStateError,
    );
  });

  test('assertReleaseSafe passes for https, and for anything in debug', () {
    Env.assertReleaseSafe(isRelease: true);
    Env.assertReleaseSafe(isRelease: true, apiBaseUrl: 'https://x');
    Env.assertReleaseSafe(isRelease: false, apiBaseUrl: 'http://x');
  });
}
