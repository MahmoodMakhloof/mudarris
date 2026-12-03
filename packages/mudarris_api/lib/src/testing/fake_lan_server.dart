import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../exams/lan_proof.dart';

/// An in-process LAN exam server (`docs/LAN_EXAM_PROTOCOL.md`): server proof, challenge-response
/// login, a minimal `/exam` page, `/api/presence` and a UDP beacon. For tests only.
///
/// [secrets] has the teacher app's storage shape:
/// `{current:{version,secret}, previous:{version,secret,validUntil}|null}`; `validUntil` is a
/// [DateTime] or an ISO-8601 string. [roster] holds the student ids allowed to sit the exam.
class FakeLanServer {
  FakeLanServer._(
    this._server,
    this.tenantId,
    this.examId,
    this._secrets,
    this._roster,
    this._beaconPort,
    this._now,
  );

  final HttpServer _server;
  final String tenantId;
  final String examId;
  final Map<String, Object?> _secrets;
  final Set<String> _roster;
  final int _beaconPort;
  final DateTime Function() _now;

  final Map<String, DateTime> _nonces = {}; // insertion order = age
  final Set<String> _approved = {};
  final Set<String> _sessions = {};
  final Map<String, List<DateTime>> _failures = {};
  final Map<String, List<DateTime>> _challenges = {};
  RawDatagramSocket? _udp;
  final _rng = Random.secure();

  /// Events posted to `/api/presence`, in order.
  final List<String> presenceEvents = [];

  /// When false `/auth` answers `403 exam_not_running`.
  bool examRunning = true;

  static Future<FakeLanServer> start({
    required String tenantId,
    required Map<String, Object?> secrets,
    Iterable<String> roster = const [],
    String examId = '8a1f2c3d-0000-4000-8000-0000000000e1',
    int port = 0,

    /// UDP port the beacon is sent to (loopback). Never use 45454 in tests.
    int beaconPort = 45999,
    DateTime Function()? now,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    final fake = FakeLanServer._(
      server,
      tenantId,
      examId,
      secrets,
      roster.map((e) => e.toLowerCase()).toSet(),
      beaconPort,
      now ?? DateTime.now,
    );
    server.listen(fake._handle);
    return fake;
  }

  Uri get base => Uri.parse('http://127.0.0.1:${_server.port}');

  /// Lets a browser `cardCode` login through on its next `/auth`.
  void approveCard(String cardCode) => _approved.add(cardCode);

  /// Sends one beacon datagram to the configured UDP port.
  Future<void> beacon() async {
    final udp = _udp ??= await RawDatagramSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    final data = utf8.encode(
      jsonEncode({
        'app': 'mudarris-exam/1',
        'port': _server.port,
        'tenantId': tenantId,
        'examId': examId,
      }),
    );
    udp.send(data, InternetAddress.loopbackIPv4, _beaconPort);
  }

  Future<void> close() async {
    _udp?.close();
    await _server.close(force: true);
  }

  // ---- secrets -------------------------------------------------------------

  /// The secret for [version] if it is current, or previous and still valid.
  String? _secretFor(int version) {
    final cur = _secrets['current'] as Map?;
    if (cur != null && cur['version'] == version) {
      return cur['secret'] as String;
    }
    final prev = _secrets['previous'] as Map?;
    if (prev != null && prev['version'] == version) {
      final v = prev['validUntil'];
      final until = v is DateTime ? v : DateTime.parse(v as String);
      if (_now().isBefore(until)) return prev['secret'] as String;
    }
    return null;
  }

  // ---- http ----------------------------------------------------------------

  Future<void> _handle(HttpRequest req) async {
    try {
      final p = req.uri.path;
      if (req.method == 'GET' && p == '/api/lan-proof') return _proof(req);
      if (req.method == 'GET' && p == '/auth/challenge') {
        return _challenge(req);
      }
      if (req.method == 'POST' && p == '/auth') return await _auth(req);
      if (req.method == 'GET' && p == '/exam') return _exam(req);
      if (req.method == 'GET' && p == '/done') return _done(req);
      if (req.method == 'POST' && p == '/api/presence') {
        return await _presence(req);
      }
      await _json(req, 404, {'error': 'not_found'});
    } catch (_) {
      await _json(req, 500, {'error': 'internal'});
    }
  }

  Future<void> _json(
    HttpRequest req,
    int status,
    Object body, {
    int? retryAfter,
  }) async {
    req.response
      ..statusCode = status
      ..headers.contentType = ContentType.json;
    if (retryAfter != null) {
      req.response.headers.set('retry-after', '$retryAfter');
    }
    req.response.write(jsonEncode(body));
    await req.response.close();
  }

  Future<void> _proof(HttpRequest req) async {
    final nonce = req.uri.queryParameters['nonce'] ?? '';
    final version = int.tryParse(req.uri.queryParameters['version'] ?? '');
    if (!RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(nonce) || version == null) {
      return _json(req, 400, {'error': 'bad_request'});
    }
    final secret = _secretFor(version);
    if (secret == null) return _json(req, 404, {'error': 'unknown_version'});
    return _json(req, 200, {
      'tenantId': tenantId,
      'version': version,
      'proof': lanProof(secretB64url: secret, version: version, nonce: nonce),
    });
  }

  Future<void> _challenge(HttpRequest req) {
    // At most 10 per IP per 10 s (docs/LAN_EXAM_PROTOCOL.md).
    final ip = req.connectionInfo?.remoteAddress.address ?? '';
    final now = _now();
    final recent = _challenges.putIfAbsent(ip, () => [])
      ..removeWhere((t) => now.difference(t) >= const Duration(seconds: 10));
    if (recent.length >= 10) {
      return _json(req, 429, {
        'error': 'rate_limited',
        'retryAfter': _retryAfter(recent.first, 10),
      }, retryAfter: _retryAfter(recent.first, 10));
    }
    recent.add(now);
    final nonce = base64Url
        .encode(List.generate(16, (_) => _rng.nextInt(256)))
        .replaceAll('=', '');
    _nonces[nonce] = _now();
    while (_nonces.length > 200) {
      _nonces.remove(_nonces.keys.first);
    }
    return _json(req, 200, {'nonce': nonce});
  }

  /// Whole seconds (at least 1) until [first] + [windowSeconds] has passed.
  int _retryAfter(DateTime first, int windowSeconds) {
    final left = first.add(Duration(seconds: windowSeconds)).difference(_now());
    return max(1, (left.inMilliseconds / 1000).ceil());
  }

  /// Consumes [nonce]; true only when it was issued, unused and under 60 s old.
  bool _consume(String nonce) {
    final at = _nonces.remove(nonce);
    return at != null && _now().difference(at) < const Duration(seconds: 60);
  }

  Future<void> _auth(HttpRequest req) async {
    final ip = req.connectionInfo?.remoteAddress.address ?? '';
    final cutoff = _now().subtract(const Duration(minutes: 10));
    final fails = _failures.putIfAbsent(ip, () => [])
      ..removeWhere((t) => t.isBefore(cutoff));
    if (fails.length >= 5) {
      final wait = _retryAfter(fails.first, 600);
      return _json(req, 429, {
        'error': 'too_many_attempts',
        'retryAfter': wait,
      }, retryAfter: wait);
    }

    Future<void> bad() {
      fails.add(_now());
      return _json(req, 401, {'error': 'bad_ticket'});
    }

    final Object? raw;
    try {
      raw = jsonDecode(await utf8.decoder.bind(req).join());
    } on FormatException {
      return _json(req, 400, {'error': 'bad_request'});
    }
    if (raw is! Map) return _json(req, 400, {'error': 'bad_request'});
    if (!examRunning) return _json(req, 403, {'error': 'exam_not_running'});

    if (raw['cardCode'] is String) {
      final code = raw['cardCode'] as String;
      if (_approved.contains(code)) return _ok(req);
      return _json(req, 202, {
        'status': 'awaiting_approval',
        'pollAfterMs': 2000,
      });
    }

    final studentId = raw['studentId'];
    final version = raw['ticketVersion'];
    final deviceId = raw['deviceId'];
    final nonce = raw['nonce'];
    final response = raw['response'];
    if (studentId is! String ||
        version is! int ||
        deviceId is! String ||
        nonce is! String ||
        response is! String) {
      return _json(req, 400, {'error': 'bad_request'});
    }
    final nonceOk = _consume(nonce); // consumed on any outcome
    final secret = _secretFor(version);
    if (!nonceOk || secret == null) return bad();
    final ticket = lanTicket(
      secretB64url: secret,
      version: version,
      studentId: studentId,
    );
    final expected = lanAuthResponse(
      ticketHex: ticket,
      examId: examId,
      nonce: nonce,
      deviceId: deviceId,
    );
    if (!constantTimeEquals(expected, response)) return bad();
    if (!_roster.contains(studentId.toLowerCase())) {
      return _json(req, 202, {
        'status': 'awaiting_approval',
        'pollAfterMs': 2000,
      });
    }
    return _ok(req);
  }

  Future<void> _ok(HttpRequest req) {
    final token = base64Url
        .encode(List.generate(18, (_) => _rng.nextInt(256)))
        .replaceAll('=', '');
    _sessions.add(token);
    return _json(req, 200, {'session': token, 'examUrl': '/exam?s=$token'});
  }

  Future<void> _html(HttpRequest req, String body) async {
    req.response
      ..statusCode = 200
      ..headers.contentType = ContentType.html
      ..write(body);
    await req.response.close();
  }

  /// `/exam?s=<token>`: the page takes the token from the address itself
  /// (the real page then stores it and strips it from the history).
  Future<void> _exam(HttpRequest req) {
    final s = (req.uri.queryParameters['s'] ?? '').replaceAll(
      RegExp(r'[^A-Za-z0-9_-]'),
      '',
    );
    return _html(
      req,
      '<!doctype html><html lang="ar" dir="rtl"><body data-session="$s">'
      'exam</body></html>',
    );
  }

  /// `/done?s=<token>&reason=submitted|timed_out|blocked|ended`: where the
  /// real page navigates once the attempt is final.
  Future<void> _done(HttpRequest req) {
    const reasons = {'submitted', 'timed_out', 'blocked', 'ended'};
    final r = req.uri.queryParameters['reason'] ?? '';
    final reason = reasons.contains(r) ? r : 'ended';
    return _html(
      req,
      '<!doctype html><html lang="ar" dir="rtl"><body data-reason="$reason">'
      'done</body></html>',
    );
  }

  /// The session token of a student route: `?s=`, `?t=` or a Bearer header.
  String? _sessionOf(HttpRequest req) {
    final q = req.uri.queryParameters;
    final auth = req.headers.value('authorization') ?? '';
    final bearer = auth.startsWith('Bearer ') ? auth.substring(7) : null;
    return q['s'] ?? q['t'] ?? bearer;
  }

  /// Student routes cap the body at 64 KB (`413 too_large`).
  static const _maxBody = 64 * 1024;

  Future<void> _presence(HttpRequest req) async {
    final session = _sessionOf(req);
    if (session == null || !_sessions.contains(session)) {
      return _json(req, 401, {'error': 'unauthorized'});
    }
    final bytes = <int>[];
    await for (final chunk in req) {
      bytes.addAll(chunk);
      if (bytes.length > _maxBody) {
        return _json(req, 413, {'error': 'too_large'});
      }
    }
    Object? raw;
    try {
      raw = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      return _json(req, 400, {'error': 'bad_request'});
    }
    final event = raw is Map ? raw['event'] : null;
    const allowed = {'hidden', 'visible', 'multi_window', 'left_app'};
    if (event is! String || !allowed.contains(event)) {
      return _json(req, 400, {'error': 'bad_request'});
    }
    presenceEvents.add(event);
    return _json(req, 200, {'ok': true});
  }
}
