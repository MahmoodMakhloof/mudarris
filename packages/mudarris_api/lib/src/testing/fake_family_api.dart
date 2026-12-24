import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../core/canonical_json.dart';
import '../family/models/me.dart' show FamilyScope;

/// One request the fake saw. [path] is relative to the base URL and carries the
/// query string when there is one (`/family/attendance?month=2026-12`).
typedef FakeFamilyRequest = ({
  String method,
  String path,
  String? authToken,
  String? ifNoneMatch,
  String? body,
});

class _Code {
  _Code(
    this.code,
    this.scope,
    this.studentId,
    this.studentName,
    this.tenantId,
    this.tenantName,
    this.bodies,
  );
  final String code;
  final FamilyScope scope;
  final String studentId;
  final String studentName;
  final String tenantId;
  final String tenantName;
  final Map<String, Object?> bodies;
  bool active = true;

  /// What `/family/consent` answers this code; null while nobody is asked.
  Map<String, Object?>? consent;
}

class _Force {
  _Force(this.path, this.status, this.token, this.times);
  final String path;
  final int status;
  final String? token;
  int? times;
}

/// An in-memory family API (`docs/FAMILY_API.md`) behind a `MockClient`.
///
/// Auth runs before everything else (a `401` beats a `304`); a student token on
/// `/family/money` is `403 forbidden_scope`; every `GET /family/*` carries the
/// server's ETag (`"f1.<22 chars>"`, quotes included) and honours `If-None-Match`.
class FakeFamilyApi {
  FakeFamilyApi({Uri? baseUrl})
    : baseUrl = baseUrl ?? Uri.parse('https://mudarris.online/api');

  final Uri baseUrl;

  /// Every request, in order.
  final List<FakeFamilyRequest> requests = [];

  late final http.Client client = MockClient(_handle);

  final _codes = <String, _Code>{};
  final _tokens = <String, _Code>{}; // device token -> code
  final _bodies = <String, Object?>{}; // 'scope|path' -> body
  final _forces = <_Force>[];
  final _rnd = Random(7);
  var _n = 0;

  /// The fake LAN secret of [tenantId] (32 bytes, deterministic).
  List<int> lanSecret(String tenantId) =>
      sha256.convert(utf8.encode('fake-lan-secret|$tenantId')).bytes;

  String _newCode() {
    // The server's (Crockford): no I, L, O or U.
    const alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
    String four() =>
        List.generate(4, (_) => alphabet[_rnd.nextInt(alphabet.length)]).join();
    return '${four()}-${four()}-${four()}';
  }

  /// Issues an access code. [bodies] (path -> JSON) answer for this code's
  /// devices only and win over [setBody].
  String issueCode(
    FamilyScope scope, {
    String? studentId,
    String? studentName,
    String? tenantId,
    String? tenantName,
    Map<String, Object?>? bodies,
  }) {
    final n = ++_n;
    final code = _newCode();
    _codes[_norm(code)] = _Code(
      code,
      scope,
      studentId ?? 'student-$n',
      studentName ?? 'طالب $n',
      tenantId ?? 'tenant-$n',
      tenantName ?? 'مدرس $n',
      {...?bodies},
    );
    return code;
  }

  /// The teacher rotates [code]: it stops redeeming and every device already
  /// redeemed from it gets `401`. Returns the replacement code.
  String rotate(String code) {
    final old = _codes[_norm(code)];
    if (old == null) throw ArgumentError.value(code, 'code', 'unknown');
    old.active = false;
    final fresh = issueCode(
      old.scope,
      studentId: old.studentId,
      studentName: old.studentName,
      tenantId: old.tenantId,
      tenantName: old.tenantName,
      bodies: old.bodies,
    );
    return fresh;
  }

  /// The teacher revokes one device: that token gets `401`.
  void revokeDevice(String token) => _tokens.remove(token);

  /// Sets the body of [path] (may include a query string) for [scope], or for
  /// the devices of [code] only.
  void setBody(String path, FamilyScope scope, Object? json, {String? code}) {
    if (code != null) {
      final c = _codes[_norm(code)];
      if (c == null) throw ArgumentError.value(code, 'code', 'unknown');
      c.bodies[path] = json;
    } else {
      _bodies['${scope.wire}|$path'] = json;
    }
  }

  /// Asks the guardian behind [code] for his consent to [text]; [given] when he agreed before.
  void askConsent(
    String code, {
    int version = 1,
    String text = 'نص الموافقة',
    bool given = false,
  }) => _codes[_norm(code)]!.consent = {
    'version': version,
    'text': text,
    'status': given ? 'given' : 'none',
    'at': given ? '2026-12-01T10:00:00.000Z' : null,
    'source': given ? 'link' : null,
    'guardianName': given ? 'ولي الأمر' : null,
  };

  /// Appends in-app notifications to [code]'s `/family/notifications` body.
  void pushNotifications(String code, List<Map<String, Object?>> items) {
    final c = _codes[_norm(code)];
    if (c == null) throw ArgumentError.value(code, 'code', 'unknown');
    final cur = c.bodies['/family/notifications'];
    final list = [
      if (cur is Map && cur['items'] is List) ...(cur['items'] as List),
    ];
    list.insertAll(0, items);
    c.bodies['/family/notifications'] = {
      'items': list,
      'next': null,
      'unseen': list.where((i) => i['seen'] != true).length,
    };
  }

  /// Answers [status] (`429`, `500`, ...) on [path] (no query) with the error
  /// envelope, after auth. Limited to [token]'s requests when given; [times]
  /// null means until [clearForce].
  void force(String path, int status, {String? token, int? times}) =>
      _forces.add(_Force(path, status, token, times));

  void clearForce([String? path]) =>
      _forces.removeWhere((f) => path == null || f.path == path);

  /// The server's ETag for [body] under [scope], quotes included.
  static String etagFor(FamilyScope scope, Object? body) {
    final h = sha256.convert(
      utf8.encode('f1|${scope.wire}|${canonicalJson(body)}'),
    );
    final b64 = base64Url.encode(h.bytes).replaceAll('=', '');
    return '"f1.${b64.substring(0, 22)}"';
  }

  static String _norm(String code) =>
      code.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase();

  static http.Response _json(
    Object? body,
    int status, [
    Map<String, String>? headers,
  ]) => http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    status,
    headers: {'content-type': 'application/json; charset=utf-8', ...?headers},
  );

  static http.Response _error(int status, String code, String message) =>
      _json({
        'error': {'code': code, 'message': message},
      }, status);

  Object? _bodyFor(_Code c, String full, String path) {
    if (c.bodies.containsKey(full)) return c.bodies[full];
    if (c.bodies.containsKey(path)) return c.bodies[path];
    final key = '${c.scope.wire}|';
    if (_bodies.containsKey('$key$full')) return _bodies['$key$full'];
    if (_bodies.containsKey('$key$path')) return _bodies['$key$path'];
    if (path == '/family/notification-preferences') {
      return {
        'mutedKinds': <String>[],
        'available': [
          for (final k in _kinds)
            if (c.scope == FamilyScope.parent || k != 'payment_recorded') k,
        ],
      };
    }
    if (path == '/family/consent') {
      return {'consent': c.scope == FamilyScope.parent ? c.consent : null};
    }
    if (path == '/family/me') {
      return {
        'scope': c.scope.wire,
        'student': {'id': c.studentId, 'name': c.studentName},
        'tenant': {'id': c.tenantId, 'displayName': c.tenantName},
      };
    }
    return {'path': path, 'scope': c.scope.wire};
  }

  Future<http.Response> _handle(http.Request req) async {
    final base = baseUrl.pathSegments.where((s) => s.isNotEmpty).toList();
    final segs = req.url.pathSegments.where((s) => s.isNotEmpty).toList();
    final under =
        req.url.host == baseUrl.host &&
        segs.length >= base.length &&
        List.generate(base.length, (i) => segs[i] == base[i]).every((x) => x);
    final path = '/${(under ? segs.sublist(base.length) : segs).join('/')}';
    final query = req.url.queryParameters;
    final sortedQuery = (query.keys.toList()..sort())
        .map(
          (k) =>
              '${Uri.encodeQueryComponent(k)}=${Uri.encodeQueryComponent(query[k]!)}',
        )
        .join('&');
    final full = sortedQuery.isEmpty ? path : '$path?$sortedQuery';
    final auth = req.headers['authorization'];
    final token = (auth != null && auth.startsWith('Family '))
        ? auth.substring(7)
        : null;
    final inm = req.headers['if-none-match'];
    requests.add((
      method: req.method,
      path: sortedQuery.isEmpty ? path : '$path?${req.url.query}',
      authToken: token,
      ifNoneMatch: inm,
      body: req.body.isEmpty ? null : req.body,
    ));
    if (!under) return _error(404, 'not_found', 'Not found');

    if (path == '/family/redeem' && req.method == 'POST') return _redeem(req);

    final c = token == null ? null : _tokens[token];
    if (c == null || !c.active) {
      return _error(401, 'unauthorized', 'Invalid device token');
    }

    if (path == '/family/money' && c.scope != FamilyScope.parent) {
      return _error(403, 'forbidden_scope', 'Parent scope required');
    }
    for (final f in _forces) {
      if (f.path != path || (f.token != null && f.token != token)) continue;
      final left = f.times;
      if (left != null) {
        if (left <= 0) continue;
        f.times = left - 1;
      }
      return _error(
        f.status,
        f.status == 429 ? 'rate_limited' : 'internal_error',
        'Injected failure',
      );
    }

    if (path == '/family/notification-preferences' && req.method == 'PUT') {
      return _putPrefs(c, req);
    }
    if (path == '/family/consent' && req.method == 'POST') {
      return _giveConsent(c, req);
    }
    if (req.method != 'GET') return http.Response('', 204);
    if (path == '/family/exam-lan/credentials') return _lan(c);

    final body = _bodyFor(c, full, path);
    final etag = etagFor(c.scope, body);
    final headers = {
      'etag': etag,
      'cache-control': 'private, no-cache',
      'vary': 'Authorization',
    };
    if (inm != null && _matches(inm, etag)) {
      return http.Response('', 304, headers: headers);
    }
    return _json(body, 200, headers);
  }

  static bool _matches(String header, String etag) => header
      .split(',')
      .map((e) => e.trim())
      .any(
        (e) => e == '*' || (e.startsWith('W/') ? e.substring(2) : e) == etag,
      );

  static const _kinds = [
    'attendance_present',
    'attendance_absent',
    'homework',
    'homework_set',
    'class_change',
    'payment_recorded',
    'invoice_extra',
    'fees_due',
    'exam_result',
    'daily_summary',
  ];

  /// Replaces the mute list: the next GET shows it. Strict like the server:
  /// unknown, duplicate or (student) money kinds are `400`.
  http.Response _putPrefs(_Code c, http.Request req) {
    const key = '/family/notification-preferences';
    final cur = c.bodies[key] ?? _bodies['${c.scope.wire}|$key'];
    final available = cur is Map && cur['available'] is List
        ? [for (final k in cur['available'] as List) k as String]
        : [
            for (final k in _kinds)
              if (c.scope == FamilyScope.parent ||
                  !const {
                    'payment_recorded',
                    'invoice_extra',
                    'fees_due',
                  }.contains(k))
                k,
          ];
    Object? body;
    try {
      body = jsonDecode(req.body);
    } catch (_) {}
    final raw = body is Map ? body['mutedKinds'] : null;
    final muted = raw is List ? [for (final k in raw) k] : null;
    if (muted == null ||
        muted.any((k) => k is! String || !available.contains(k)) ||
        muted.toSet().length != muted.length) {
      return _error(400, 'validation_failed', 'Bad mutedKinds');
    }
    final out = {
      'mutedKinds': [
        for (final k in available)
          if (muted.contains(k)) k,
      ],
      'available': available,
    };
    c.bodies[key] = out;
    return _json(out, 200);
  }

  /// The server's answers: `403` for a student's key, `409` for another text than the one asked for.
  http.Response _giveConsent(_Code c, http.Request req) {
    if (c.scope != FamilyScope.parent) {
      return _error(403, 'forbidden_scope', 'Only the guardian can consent');
    }
    final body = (jsonDecode(req.body) as Map).cast<String, Object?>();
    final asked = c.consent;
    if (asked == null || body['version'] != asked['version']) {
      return _error(409, 'consent_changed', 'The consent text has changed');
    }
    if (asked['status'] != 'given') {
      c.consent = {
        ...asked,
        'status': 'given',
        'at': '2026-12-24T05:00:00.000Z',
        'source': 'family_app',
        'guardianName': body['guardianName'],
      };
    }
    return _json({
      for (final k in ['status', 'at', 'source', 'guardianName'])
        k: c.consent![k],
    }, 200);
  }

  http.Response _redeem(http.Request req) {
    Object? body;
    try {
      body = jsonDecode(req.body);
    } catch (_) {}
    final raw = body is Map ? body['code'] : null;
    final c = raw is String ? _codes[_norm(raw)] : null;
    if (c == null || !c.active) {
      return _error(404, 'invalid_code', 'Invalid code');
    }
    final token = 'fake-dev-${++_n}-${_rnd.nextInt(1 << 30).toRadixString(36)}';
    _tokens[token] = c;
    return _json({
      'scope': c.scope.wire,
      'student': {'id': c.studentId, 'name': c.studentName},
      'tenant': {'id': c.tenantId, 'displayName': c.tenantName},
      'deviceToken': token,
    }, 200);
  }

  http.Response _lan(_Code c) {
    final secret = lanSecret(c.tenantId);
    String hmacHex(List<int> key, String msg) =>
        Hmac(sha256, key).convert(utf8.encode(msg)).toString();
    final challenges = <Map<String, Object?>>[];
    for (var i = 0; i < 10; i++) {
      final nonce = base64Url
          .encode(List.generate(16, (_) => _rnd.nextInt(256)))
          .replaceAll('=', '');
      challenges.add({
        'version': 1,
        'nonce': nonce,
        'proof': hmacHex(secret, 'mudarris-exam|v1|$nonce'),
      });
    }
    return _json(
      {
        'tenantId': c.tenantId,
        'studentId': c.studentId,
        'tickets': [
          {
            'version': 1,
            'ticket': hmacHex(
              secret,
              'mudarris-exam-login|v1|${c.studentId.toLowerCase()}',
            ),
          },
        ],
        'challenges': challenges,
      },
      200,
      {'cache-control': 'no-store'},
    );
  }
}
