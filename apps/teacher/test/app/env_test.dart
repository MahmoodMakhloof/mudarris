// Env: --dart-define inputs only (Global Constraints), base URL per ledger X1 /
// ruling P3-1: https://mudarris.online/api, and the socket keeps the /api path.
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/app/env.dart';

void main() {
  test('defaults (no --dart-define): X1 base URLs, push disabled', () {
    expect(Env.apiBaseUrl, 'https://mudarris.online/api');
    expect(Env.webBaseUrl, 'https://mudarris.online');
    expect(Env.fcmApiKey, isEmpty);
    expect(Env.fcmAppId, isEmpty);
    expect(Env.fcmProjectId, isEmpty);
    expect(Env.fcmSenderId, isEmpty);
    expect(Env.pushConfigured, isFalse);
  });

  test('wsUrl swaps https for wss and appends /sync/ws after the base path', () {
    expect(Env.wsUrl, Uri.parse('wss://mudarris.online/api/sync/ws'));
    expect(
      Env.wsUrlFor('https://mudarris.online/api'),
      Uri.parse('wss://mudarris.online/api/sync/ws'),
    );
    expect(
      Env.wsUrlFor('https://mudarris.online/api/'),
      Uri.parse('wss://mudarris.online/api/sync/ws'),
    );
    expect(
      Env.wsUrlFor('https://api.mudarris.online'),
      Uri.parse('wss://api.mudarris.online/sync/ws'),
    );
    expect(
      Env.wsUrlFor('http://10.0.2.2:3000'),
      Uri.parse('ws://10.0.2.2:3000/sync/ws'),
    );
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
