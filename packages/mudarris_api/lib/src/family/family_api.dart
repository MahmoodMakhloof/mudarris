import '../core/consent.dart';
import '../http/api_client.dart';
import 'models/lan_credentials.dart';
import 'models/notifications.dart';
import 'models/prefs.dart';
import 'models/me.dart';

/// A `GET /family/*` answer. A `304` has `body == null` and `etag == null`: keep the
/// cached body (and the ETag you already hold).
class FamilyResponse {
  const FamilyResponse(this.status, this.etag, this.body);

  final int status;

  /// The `ETag` exactly as received, quotes included; only set for a `200`.
  final String? etag;
  final Map<String, dynamic>? body;

  bool get notModified => status == 304;
}

/// The family device routes (`docs/FAMILY_API.md`).
///
/// Every authenticated call is `AuthMode.none` plus an explicit
/// `Authorization: Family <token>`: the token is chosen per call (one per stored key),
/// and a `401` is final (the caller drops that key), so nothing is ever refreshed or
/// retried here. Errors surface as `ApiException` / `NetworkException`.
class FamilyApi {
  /// [isRelease] defaults to the compile-time product mode; a release build refuses a
  /// non-https base URL (the LAN exam server is the only cleartext peer, and it is not
  /// reached through this class).
  FamilyApi(this._api, {bool? isRelease}) {
    final release = isRelease ?? const bool.fromEnvironment('dart.vm.product');
    if (release && _api.baseUrl.scheme != 'https') {
      throw StateError(
        'FamilyApi requires an https base URL in release builds',
      );
    }
  }

  final ApiClient _api;

  Map<String, String> _auth(String token) => {'authorization': 'Family $token'};

  /// `POST /family/redeem`. Sends [code] as typed: the server tolerates case and punctuation.
  Future<RedeemResult> redeem(String code, {String? deviceName}) async {
    final r = await _api.send(
      'POST',
      '/family/redeem',
      json: {'code': code, 'deviceName': ?deviceName},
      auth: AuthMode.none,
    );
    return RedeemResult.fromJson(r.jsonMap);
  }

  /// Any `GET /family/*` ([path] such as `/family/home`). Sends [ifNoneMatch] byte for byte.
  Future<FamilyResponse> get(
    String deviceToken,
    String path, {
    Map<String, String>? query,
    String? ifNoneMatch,
  }) async {
    if (!path.startsWith('/family/')) {
      throw ArgumentError.value(path, 'path', 'must start with /family/');
    }
    final r = await _api.send(
      'GET',
      path,
      query: query,
      headers: {..._auth(deviceToken), 'if-none-match': ?ifNoneMatch},
      auth: AuthMode.none,
    );
    if (r.status == 304) return FamilyResponse(304, null, null);
    return FamilyResponse(r.status, r.headers['etag'], r.jsonMap);
  }

  Future<void> pushToken(String deviceToken, String fcmToken) async {
    await _api.send(
      'PUT',
      '/family/push-token',
      json: {'token': fcmToken},
      headers: _auth(deviceToken),
      auth: AuthMode.none,
    );
  }

  Future<void> deletePushToken(String deviceToken) async {
    await _api.send(
      'DELETE',
      '/family/push-token',
      headers: _auth(deviceToken),
      auth: AuthMode.none,
    );
  }

  Future<NotificationPrefs> prefs(String deviceToken) async {
    final r = await _api.send(
      'GET',
      '/family/notification-preferences',
      headers: _auth(deviceToken),
      auth: AuthMode.none,
    );
    return NotificationPrefs.fromJson(r.jsonMap);
  }

  /// Replaces the whole mute list. Throws [ArgumentError] for an unknown kind (unsendable).
  Future<NotificationPrefs> setPrefs(
    String deviceToken,
    List<FamilyNotificationKind> mutedKinds,
  ) async {
    if (mutedKinds.contains(FamilyNotificationKind.unknown)) {
      throw ArgumentError.value(mutedKinds, 'mutedKinds', 'unknown kind');
    }
    final r = await _api.send(
      'PUT',
      '/family/notification-preferences',
      json: {
        'mutedKinds': [for (final k in mutedKinds) k.wire],
      },
      headers: _auth(deviceToken),
      auth: AuthMode.none,
    );
    return NotificationPrefs.fromJson(r.jsonMap);
  }

  /// `POST /family/notifications/seen` (`204`).
  Future<void> seen(String deviceToken, String upTo) async {
    await _api.send(
      'POST',
      '/family/notifications/seen',
      json: {'upTo': upTo},
      headers: _auth(deviceToken),
      auth: AuthMode.none,
    );
  }

  /// `GET /family/consent`: null while nobody is asked, and for a student's key.
  Future<ConsentAsk?> consent(String deviceToken) async {
    final r = await _api.send(
      'GET',
      '/family/consent',
      headers: _auth(deviceToken),
      auth: AuthMode.none,
    );
    final ask = r.jsonMap['consent'];
    return ask == null
        ? null
        : ConsentAsk.fromJson((ask as Map).cast<String, dynamic>());
  }

  /// `POST /family/consent`: the guardian agrees to the text he read. `409 consent_changed` when it is another one by now.
  Future<ConsentState> giveConsent(
    String deviceToken, {
    required int version,
    required String guardianName,
  }) async {
    final r = await _api.send(
      'POST',
      '/family/consent',
      json: {'version': version, 'guardianName': guardianName},
      headers: _auth(deviceToken),
      auth: AuthMode.none,
    );
    return ConsentState.fromJson(r.jsonMap);
  }

  /// `GET /family/exam-lan/credentials`: never cached, no ETag.
  Future<LanCredentials> lanCredentials(String deviceToken) async {
    final r = await _api.send(
      'GET',
      '/family/exam-lan/credentials',
      headers: _auth(deviceToken),
      auth: AuthMode.none,
    );
    return LanCredentials.fromJson(r.jsonMap);
  }

  /// `GET /family/invite-link` («ادعُ مدرس تاني»): share text and join URL. `404` when the
  /// tenant has no public invite code.
  Future<InviteLink> inviteLink(String deviceToken) async {
    final r = await _api.send(
      'GET',
      '/family/invite-link',
      headers: _auth(deviceToken),
      auth: AuthMode.none,
    );
    return InviteLink.fromJson(r.jsonMap);
  }
}

/// A family invite: ready-to-send [text] (already contains [url]) and the join [url].
class InviteLink {
  InviteLink.fromJson(Map<String, dynamic> j)
    : text = j['text'] as String,
      url = j['url'] as String;

  final String text;
  final String url;
}
