part of 'exam_server.dart';

final _uuidRe = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);
final _nonceRe = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

/// `7k3m-9pq2`, ` 7K3M 9PQ2 ` and `7K3M9PQ2` are one card code (Crockford: `I`
/// and `L` are `1`, `O` is `0`).
String _normalizeCardCode(String raw) => raw
    .toUpperCase()
    .replaceAll(RegExp(r'[-\s]'), '')
    .replaceAll(RegExp('[IL]'), '1')
    .replaceAll('O', '0');

/// Public routes: the pages, the tenant proof, the challenge and the login
/// (docs/LAN_EXAM_PROTOCOL.md "Server proof" and "Student login").
extension _AuthRoutes on ExamServer {
  void _mountAuthRoutes(Router r) {
    r
      ..get('/', _handleLoginPage)
      ..get('/font/<weight>', _handleFont)
      ..get('/api/brand', (Request _) => _json(_brand.toJson()))
      ..get('/api/lan-proof', _handleLanProof)
      ..get('/auth/challenge', _handleChallenge)
      ..post('/auth', _handleAuth);
  }

  Future<Response> _handleLoginPage(Request request) async => Response.ok(
    await _pages!.loginPage(_brand),
    headers: {
      'Content-Type': 'text/html; charset=utf-8',
      'Cache-Control': 'no-store',
    },
  );

  Future<Response> _handleFont(Request request, String weight) async {
    final asset = ExamPages.fontAssets[weight];
    if (asset == null) return _json({'error': 'not_found'}, status: 404);
    final data = await _loadBytes(asset);
    return Response.ok(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      headers: {
        'Content-Type': 'font/woff2',
        'Cache-Control': 'public, max-age=604800',
      },
    );
  }

  Response _handleLanProof(Request request) {
    final q = request.url.queryParameters;
    final nonce = q['nonce'] ?? '';
    final version = int.tryParse(q['version'] ?? '');
    if (!_nonceRe.hasMatch(nonce) || version == null) {
      return _json({'error': 'bad_request'}, status: 400);
    }
    final proof = _auth!.proof(nonce, version);
    if (proof == null) return _json({'error': 'unknown_version'}, status: 404);
    return _json({'tenantId': _tenantId, 'version': version, 'proof': proof});
  }

  /// A nonce per request, at most 10 per IP per 10 s (the nonce store evicts the
  /// oldest beyond 200, so one device could otherwise flush the others').
  Response _handleChallenge(Request request) {
    final ip = _clientIp(request);
    final wait = _challenges.blockedFor(ip);
    if (wait != null) {
      final secs = max(1, (wait.inMilliseconds / 1000).ceil());
      return _json(
        {'error': 'rate_limited', 'retryAfter': secs},
        status: 429,
        headers: {'Retry-After': '$secs'},
      );
    }
    _challenges.add(ip);
    return _json({'nonce': _auth!.issueChallenge()});
  }

  Response _tooMany(Duration wait) {
    final secs = max(1, (wait.inMilliseconds / 1000).ceil());
    return _json(
      {'error': 'too_many_attempts', 'retryAfter': secs},
      status: 429,
      headers: {'Retry-After': '$secs'},
    );
  }

  /// Consumes the nonce a request carried, if one can be read: a verification
  /// that cannot succeed removes it from the store.
  void _burnNonce(LanAuth? auth, Map<String, dynamic> body) {
    final nonce = body['nonce'];
    if (auth == null || nonce is! String) return;
    auth.verifyLogin(
      studentId: '',
      version: -1,
      nonce: nonce,
      deviceId: '',
      examId: '',
      response: '',
    );
  }

  Future<Response> _handleAuth(Request request) async {
    final ip = _clientIp(request);
    final body = await _readJson(request);
    final auth = _auth;
    // A nonce is single use whatever happens: every early answer below burns
    // the one this request carries ([_burnNonce]); [LanAuth.verifyLogin]
    // consumes it itself on the normal path.
    final locked = _failures.blockedFor(ip);
    if (locked != null) {
      _burnNonce(auth, body);
      return _tooMany(locked);
    }
    final content = _content;
    if (content == null || auth == null) {
      return _json({'error': 'exam_not_running'}, status: 403);
    }
    final exam = await _readExam(content.exam.id);
    if (exam == null ||
        _ending ||
        (exam.status != ExamStatus.running &&
            exam.status != ExamStatus.paused)) {
      _burnNonce(auth, body);
      return _json({'error': 'exam_not_running'}, status: 403);
    }

    if (body.containsKey('response')) {
      // The Family app (kiosk): the ticket never travels, only the answer to a
      // fresh challenge.
      final studentId = body['studentId'];
      final version = body['ticketVersion'];
      final deviceId = body['deviceId'];
      final nonce = body['nonce'];
      final response = body['response'];
      if (studentId is! String ||
          !_uuidRe.hasMatch(studentId) ||
          version is! int ||
          deviceId is! String ||
          deviceId.isEmpty ||
          deviceId.length > 128 ||
          nonce is! String ||
          response is! String) {
        _burnNonce(auth, body);
        return _json({'error': 'bad_request'}, status: 400);
      }
      // A response that is not 64 hex chars simply fails the comparison, after
      // the nonce has been consumed.
      final ok = auth.verifyLogin(
        studentId: studentId.toLowerCase(),
        version: version,
        nonce: nonce,
        deviceId: deviceId,
        examId: exam.id,
        response: response,
      );
      if (!ok) {
        _failures.add(ip);
        return _json({'error': 'bad_ticket'}, status: 401);
      }
      final sid = studentId.toLowerCase();
      final student = await _readStudent(sid);
      return _enter(
        studentId: sid,
        name: student?.name ?? 'طالب',
        onRoster: _isOnRoster(exam, student),
        kiosk: true,
        deviceId: deviceId,
        ip: ip,
        asksAgain: body['waiting'] == true,
      );
    }

    // A browser: the card code, and always the teacher's approval.
    final raw = body['cardCode'];
    if (raw is! String || raw.trim().isEmpty || raw.length > 64) {
      return _json({'error': 'bad_request'}, status: 400);
    }
    final code = _normalizeCardCode(raw);
    final rows = await _db.query(
      'students',
      columns: ['id'],
      where: 'card_code = ? AND deleted_at IS NULL',
      whereArgs: [code],
    );
    if (rows.isEmpty) {
      _failures.add(ip);
      return _json({'error': 'student_not_found'}, status: 404);
    }
    final sid = rows.first['id']! as String;
    final student = await _readStudent(sid);
    if (student == null) {
      _failures.add(ip);
      return _json({'error': 'student_not_found'}, status: 404);
    }
    return _enter(
      studentId: sid.toLowerCase(),
      name: student.name,
      onRoster: _isOnRoster(exam, student),
      kiosk: false,
      deviceId: null,
      ip: ip,
      asksAgain: body['waiting'] == true,
    );
  }

  /// A participant is in the exam's group or listed in `participantStudentIds`
  /// (the same rule as the server's `offRoster`), and active.
  bool _isOnRoster(ExamRow exam, StudentRow? s) {
    if (s == null || s.deletedAt != null || s.status != StudentStatus.active) {
      return false;
    }
    return exam.participantStudentIds.contains(s.id) ||
        s.groupId == exam.groupId;
  }

  Response _awaiting() =>
      _json({'status': 'awaiting_approval', 'pollAfterMs': 2000}, status: 202);

  Response _granted(LanSession s) => _json({
    'session': s.token,
    'examUrl': '/exam?s=${s.token}',
    'studentName': s.studentName,
  });

  /// Creates, resumes or queues the student's session after a good login. With
  /// [asksAgain] the page is waiting for the answer to a request it already made.
  Future<Response> _enter({
    required String studentId,
    required String name,
    required bool onRoster,
    required bool kiosk,
    required String? deviceId,
    required String ip,
    bool asksAgain = false,
  }) async {
    if (_onPaper.contains(studentId)) {
      return _json({'error': 'on_paper'}, status: 403);
    }
    // Refused: a page that is still waiting stops there instead of asking the teacher over and over. A new try asks again.
    if (!asksAgain) {
      _refused.remove(studentId);
    } else if (_refused.contains(studentId)) {
      return _json({'error': 'rejected'}, status: 403);
    }
    final content = _content!;
    var existing = _sessions[studentId];
    // A login waiting for approval is replaced by a verified one: the student
    // moved from the browser to the app.
    if (existing != null && existing.pendingApproval && kiosk && onRoster) {
      _sessions.remove(studentId);
      _persisted.remove(studentId);
      existing = null;
    }
    if (existing != null) {
      if (existing.isBlocked) {
        return _json({'error': 'blocked'}, status: 403);
      }
      if (existing.isSubmitted) {
        return _json({'error': 'already_submitted'}, status: 403);
      }
      if (existing.allowNewDevice) {
        existing
          ..allowNewDevice = false
          ..token = _token()
          ..ip = ip
          ..deviceId = deviceId
          ..clientKind = kiosk ? 'kiosk' : 'browser'
          ..isAway = false
          ..lastHeartbeat = _clock();
        _broadcast({'event': 'student_new_device', 'studentId': studentId});
        _changed();
        return existing.pendingApproval ? _awaiting() : _granted(existing);
      }
      final sameDevice = existing.deviceId != null && deviceId != null
          ? existing.deviceId == deviceId
          : existing.ip == 'unknown' || ip == 'unknown'
          ? existing.isSilentAt(_clock())
          : existing.ip == ip;
      if (!sameDevice) {
        // A phone that died, or somebody else with his code: the teacher sees who asks, and answers.
        if (!existing.newDeviceAsked && !existing.pendingApproval) {
          existing.newDeviceAsked = true;
          _needsTeacher(existing, 'new_device');
          _broadcast({
            'event': 'student_asks_new_device',
            'studentId': studentId,
          });
          _changed();
        }
        return _json({'error': 'already_in_exam'}, status: 403);
      }
      existing.lastHeartbeat = _clock();
      return existing.pendingApproval ? _awaiting() : _granted(existing);
    }

    final attempt = _nextAttempt[studentId] ?? 0;
    // A browser always waits; so does a student who is not on the roster.
    final pending = !kiosk || !onRoster;
    final now = _clock();
    final s = LanSession(
      studentId: studentId,
      studentName: name,
      token: _token(),
      ip: ip,
      attempt: attempt,
      set: content.setFor(studentId, attempt),
      startedAt: pending
          ? now
          : _firstEntryAt.putIfAbsent(studentId, () => now),
      lastHeartbeat: now,
      clientKind: kiosk ? 'kiosk' : 'browser',
      deviceId: deviceId,
    )..pendingApproval = pending;
    _sessions[studentId] = s;
    if (pending) _needsTeacher(s, 'approval');
    if (_examStarted && !pending) _maybeStartCountdown();
    _broadcast({
      'event': pending ? 'approval_requested' : 'student_joined',
      'studentId': studentId,
      'studentName': name,
      'client': s.clientKind,
    });
    _changed();
    return pending ? _awaiting() : _granted(s);
  }
}
