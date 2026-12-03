part of 'exam_server.dart';

const _letters = ['أ', 'ب', 'ج', 'د', 'هـ', 'و'];

Map<String, String> get _noStore => const {
  'Cache-Control': 'no-store, no-cache, must-revalidate, max-age=0',
  'Pragma': 'no-cache',
  'Expires': '0',
};

/// The student's own routes, each with `?s=<session>` (docs/LAN_EXAM_PROTOCOL.md
/// "Routes"): the exam page and data, answers, submit, heartbeat, presence, the
/// corrections.
extension _StudentRoutes on ExamServer {
  void _mountStudentRoutes(Router r) {
    r
      ..get('/exam', _handleExamPage)
      ..get('/done', _handleDonePage)
      ..get('/api/exam-data', _handleExamData)
      ..get('/api/question-image/<questionId>', _handleQuestionImage)
      ..post('/api/answer', _handleSaveAnswer)
      ..post('/api/submit', _handleSubmit)
      ..get('/api/my-corrections', _handleMyCorrections)
      ..post('/api/heartbeat', _handleHeartbeat)
      ..post('/api/presence', _handlePresence)
      ..post('/api/raise-hand', _handleRaiseHand)
      ..get('/api/status', _handleStatus);
  }

  Future<Response> _handleExamPage(Request request) async => Response.ok(
    await _pages!.examPage(_brand),
    headers: {
      'Content-Type': 'text/html; charset=utf-8',
      'Cache-Control': 'no-store',
    },
  );

  /// The kiosk's exit: a fixed Arabic page, no session needed, nothing from the
  /// exam in it. The `s` and `reason` of the address are never echoed except as
  /// one of four fixed lines.
  Response _handleDonePage(Request request) => Response.ok(
    ExamPages.donePage(request.url.queryParameters['reason']),
    headers: {
      'Content-Type': 'text/html; charset=utf-8',
      'Cache-Control': 'no-store',
      'Referrer-Policy': 'no-referrer',
    },
  );

  // ---- question model ------------------------------------------------------

  String _textOf(ExamFileQuestion q) {
    final ar = q.textAr;
    return ar != null && ar.trim().isNotEmpty ? ar : (q.text ?? '');
  }

  /// The options as this student sees them (shuffled by their `optionOrder`).
  List<String> _optionsFor(LanSession s, ExamFileQuestion q) {
    final count = q.optionCount ?? 0;
    if (q.optionsInImage) {
      return [for (var i = 0; i < count; i++) _letters[i % _letters.length]];
    }
    final base = q.optionsAr ?? q.options ?? const <String>[];
    final order = s.set.optionOrder[q.id.toLowerCase()];
    if (order == null) return base;
    return [
      for (final i in order)
        if (i < base.length) base[i],
    ];
  }

  double _marksOf(ExamFileQuestion q) => q.marks.hundredths / 100;

  double _totalMarks(LanSession s) => s.set.questionIds.fold(
    0.0,
    (sum, id) =>
        sum + (_content!.byId[id] == null ? 0 : _marksOf(_content!.byId[id]!)),
  );

  ExamFileQuestion? _questionOf(LanSession s, String id) =>
      s.shownIds.contains(id) ? _content!.byId[id] : null;

  // ---- exam data -----------------------------------------------------------

  /// 403 `exam_not_running` unless the exam row says `running` or `paused`
  /// (read each time, like the login). Null when the student may go on.
  Future<Response?> _notRunning() async {
    final exam = _content == null ? null : await _readExam(_content!.exam.id);
    if (exam == null ||
        _ending ||
        (exam.status != ExamStatus.running &&
            exam.status != ExamStatus.paused)) {
      return _json({'error': 'exam_not_running'}, status: 403);
    }
    return null;
  }

  Future<Response> _handleExamData(Request request) async {
    final s = _sessionOf(request);
    if (s == null) return _unauthorized();
    final stopped = await _notRunning();
    if (stopped != null) return stopped;
    final exam = _content!.exam;
    if (s.isBlocked) {
      return _json({
        'error': 'blocked',
        'blocked': true,
        'blockedReason': s.blockedReason,
      }, status: 403);
    }
    if (s.isSubmitted) {
      return _json({'alreadySubmitted': true}, status: 403);
    }
    if (s.pendingApproval) {
      return _json(
        {
          'waiting': true,
          'pendingApproval': true,
          'examTitle': exam.title,
          'status': _statusWire,
          'examStarted': _examStarted,
        },
        headers: const {'Cache-Control': 'no-store'},
      );
    }
    if (!_examStarted) {
      return _json({
        'waiting': true,
        'examTitle': exam.title,
        'status': _statusWire,
        'examStarted': false,
      }, headers: _noStore);
    }
    final questions = <Map<String, dynamic>>[];
    for (final id in s.shownIds) {
      final q = _content!.byId[id];
      if (q == null) continue;
      questions.add({
        'id': id,
        'questionText': _textOf(q),
        'hasImage': q.imageId != null,
        'hasExplanationImage': false,
        'options': q.type == QuestionType.mcq
            ? _optionsFor(s, q)
            : const <String>[],
        'choicesInImage': q.optionsInImage,
        'marks': _marksOf(q),
        // Never the answer key.
        'type': q.type.wire,
      });
    }
    return _json({
      'examTitle': exam.title,
      'subject': _brand.subject,
      'totalMarks': _totalMarks(s),
      'durationSeconds': _effectiveRemainingSeconds(s),
      'allowBack': exam.allowBack,
      'questions': questions,
      'savedAnswers': {
        for (final e in s.answers.entries)
          if (e.value != null) e.key: e.value,
        ...s.text,
      },
      'savedPhotos': s.photos,
      'isPaused': _isPaused,
      'status': _statusWire,
      'examStarted': true,
      'watermark': {
        'studentId': s.studentId,
        'studentName': s.studentName,
        'seed': _token().substring(0, 8),
        'generatedAt': DateTime.now().toIso8601String(),
      },
    }, headers: _noStore);
  }

  Future<Response> _handleQuestionImage(Request request) async {
    final s = _sessionOf(request);
    if (s == null) return _unauthorized();
    final stopped = await _notRunning();
    if (stopped != null) return stopped;
    final id = (request.params['questionId'] ?? '').toLowerCase();
    final q = _questionOf(s, id);
    final imageId = q?.imageId;
    if (q == null || imageId == null) return Response.notFound('');
    final bytes = await ExamContent.imageBytes(_db, _content!.exam.id, imageId);
    if (bytes == null) return Response.notFound('');
    return Response.ok(
      bytes,
      headers: {
        'Content-Type': _imageType(bytes),
        'Content-Length': '${bytes.length}',
        'Cache-Control': 'private, max-age=3600, immutable',
      },
    );
  }

  String _imageType(List<int> b) {
    if (b.length >= 8 && b[0] == 0x89 && b[1] == 0x50) return 'image/png';
    if (b.length >= 3 && b[0] == 0xff && b[1] == 0xd8) return 'image/jpeg';
    if (b.length >= 3 && b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46) {
      return 'image/gif';
    }
    if (b.length >= 12 && b[0] == 0x52 && b[1] == 0x49 && b[8] == 0x57) {
      return 'image/webp';
    }
    return 'application/octet-stream';
  }

  // ---- answers ---------------------------------------------------------------

  bool _hasAnswer(LanSession s, String id) =>
      s.answers[id] != null || (s.text[id]?.trim().isNotEmpty ?? false);

  /// With "no going back" an answer before the furthest one answered stays as is.
  bool _mayChangeAnswer(LanSession s, String id) {
    if (_content!.exam.allowBack) return true;
    final order = s.shownIds;
    final index = order.indexOf(id);
    if (index < 0 || !_hasAnswer(s, id)) return true;
    for (var i = order.length - 1; i > index; i--) {
      if (_hasAnswer(s, order[i])) return false;
    }
    return true;
  }

  bool _validOption(LanSession s, String id, int? option) {
    final q = _questionOf(s, id);
    if (q == null || q.type != QuestionType.mcq) return false;
    return option == null || (option >= 0 && option < (q.optionCount ?? 0));
  }

  bool _acceptsText(LanSession s, String id) {
    final q = _questionOf(s, id);
    return q != null && q.type != QuestionType.mcq;
  }

  void _storeText(LanSession s, String id, String value) {
    final limit = _questionOf(s, id)?.type == QuestionType.numeric
        ? 40
        : ExamServer.maxTextAnswerLength;
    final t = value.length > limit ? value.substring(0, limit) : value;
    // Saving the same answer again changes nothing (not even its time).
    if ((t.trim().isEmpty ? null : t) == s.text[id]) return;
    if (t.trim().isEmpty) {
      s.text.remove(id);
    } else {
      s.text[id] = t;
    }
    s.answeredAt[id] = _clock();
    s.dirty = true;
  }

  void _storeOption(LanSession s, String id, int? option) {
    if (s.answers[id] == option) return;
    s.answers[id] = option;
    s.answeredAt[id] = _clock();
    s.dirty = true;
  }

  /// Why a student cannot change anything now, or null.
  Response? _writeRefusal(LanSession s, {required bool late}) {
    if (s.isBlocked || s.isSubmitted) {
      return _json({'error': 'cannot_save'}, status: 403);
    }
    if (_isTimeUpFor(s) && !late) {
      return _json({'error': 'time_up', 'timeUp': true}, status: 403);
    }
    if (s.pendingApproval) {
      return _json({
        'error': 'pending_approval',
        'pendingApproval': true,
      }, status: 409);
    }
    if (_isPaused && !late) {
      return _json({'error': 'paused', 'paused': true}, status: 409);
    }
    return null;
  }

  Future<Response> _handleSaveAnswer(Request request) async {
    final s = _sessionOf(request);
    if (s == null) return _unauthorized();
    final late = _inLateGrace(s);
    final refused = _writeRefusal(s, late: late);
    if (refused != null) return refused;
    if (!late) {
      final stopped = await _notRunning();
      if (stopped != null) return stopped;
    }
    final body = await _readJson(request);
    final id = (body['questionId'] as String? ?? '').toLowerCase();
    if (!_mayChangeAnswer(s, id)) {
      return _json({'error': 'no_back', 'noBack': true}, status: 400);
    }
    final value = body['text'];
    if (value is String) {
      if (!_acceptsText(s, id)) {
        return _json({'error': 'invalid_answer'}, status: 400);
      }
      _storeText(s, id, value);
    } else {
      final raw = body['selectedOption'];
      final option = raw is num ? raw.toInt() : null;
      if (!_validOption(s, id, option)) {
        return _json({'error': 'invalid_answer'}, status: 400);
      }
      _storeOption(s, id, option);
    }
    if (late) unawaited(_snapshotQuietly(s));
    return _json({'saved': true, 'questionId': id});
  }

  void _mergeSubmitted(LanSession s, Object? answers) {
    if (answers is! Map) return;
    answers.forEach((key, value) {
      final id = key.toString().toLowerCase();
      if (!_mayChangeAnswer(s, id)) return;
      if (value is String) {
        if (_acceptsText(s, id)) _storeText(s, id, value);
        return;
      }
      final option = value is num ? value.toInt() : null;
      if (value != null && option == null) return;
      if (_validOption(s, id, option)) _storeOption(s, id, option);
    });
  }

  // ---- submit ----------------------------------------------------------------

  Future<Map<String, dynamic>> _submitBody(LanSession s) async => {
    'submitted': true,
    // The server works the grade out; the LAN never shows one.
    'received': true,
    'studentName': s.studentName,
    'studentId': s.studentId,
    'examTitle': _content!.exam.title,
    'submittedAt': (s.finishedAt ?? _clock()).toIso8601String(),
    'answerReview': await _showCorrections(s)
        ? _wrongAnswerItems(s)
        : const <Object>[],
  };

  Future<Response> _handleSubmit(Request request) async {
    final s = _sessionOf(request);
    if (s == null) return _unauthorized();
    if (s.isBlocked) {
      return _json({
        'error': 'blocked',
        'blockedReason': s.blockedReason,
      }, status: 403);
    }
    // A student who already finished may resend (a lost reply, the grace after
    // time-up) whatever the exam's status; anyone else needs a live exam.
    if (!s.isSubmitted && !s.isTimedOut) {
      final stopped = await _notRunning();
      if (stopped != null) return stopped;
    }
    if (s.isSubmitted || s.isTimedOut) {
      // The final submit of a student whose clock just ran out carries answers
      // whose own save may not have arrived: taken once, within the grace.
      if (_inLateGrace(s) && !s.lateMergeDone) {
        final body = await _readJson(request);
        if (body['answers'] is Map) {
          s.lateMergeDone = true;
          _mergeSubmitted(s, body['answers']);
        }
        _recordTabSwitches(s, body['tabSwitchCount']);
      }
      try {
        await _snapshot(s);
      } on Object catch (e) {
        _reportError('Saving ${s.studentName}\'s result failed: $e');
        return _json({'error': 'saving_failed', 'retry': true}, status: 503);
      }
      return _json(await _submitBody(s));
    }
    if (s.pendingApproval) {
      return _json({
        'error': 'pending_approval',
        'pendingApproval': true,
      }, status: 409);
    }
    if (!_examStarted) {
      return _json({'error': 'not_started', 'waiting': true}, status: 409);
    }
    final body = await _readJson(request);
    _recordTabSwitches(s, body['tabSwitchCount']);
    final shots = (body['screenshotAttempts'] as num?)?.toInt();
    if (shots != null && shots > s.screenshotAttempts) {
      s.screenshotAttempts = shots;
    }
    _mergeSubmitted(s, body['answers']);
    s.status = SnapshotStatus.submitted;
    s.finishedAt ??= _clock();
    // A retry after a failed save lands in the branch above, which saves again.
    try {
      await _snapshot(s);
    } on Object catch (e) {
      _reportError('Saving ${s.studentName}\'s result failed: $e');
      return _json({'error': 'saving_failed', 'retry': true}, status: 503);
    }
    _broadcast({
      'event': 'student_submitted',
      'studentId': s.studentId,
      'studentName': s.studentName,
    });
    _changed();
    try {
      onStudentSubmitted?.call(
        ExamSubmissionNotice(
          examId: _content!.exam.id,
          examTitle: _content!.exam.title,
          studentName: s.studentName,
          submittedCount: _sessions.values.where((x) => x.isSubmitted).length,
          totalCount: _sessions.length,
        ),
      );
    } on Object catch (e) {
      debugPrint('[ExamServer] onStudentSubmitted failed: $e');
    }
    return _json(await _submitBody(s));
  }

  // ---- corrections -------------------------------------------------------------

  /// The teacher allows this student to see their wrong answers (the exam row is
  /// re-read, so a toggle made while the exam runs shows at once; the loaded snapshot
  /// is the fallback when the read fails).
  Future<bool> _showCorrections(LanSession s) async {
    if (!(s.isSubmitted || s.isTimedOut)) return false;
    ExamRow? exam = _liveExam;
    try {
      exam = await _readExam(_content!.exam.id) ?? exam;
    } on Object {
      // The loaded row stands.
    }
    return exam?.showWrongAnswersStudentIds.contains(s.studentId) ?? false;
  }

  ExamRow? get _liveExam => _content?.exam;

  /// The student's wrong or unanswered questions for the review screen. Essays
  /// are reviewed after grading, with the grader's comments.
  List<Map<String, dynamic>> _wrongAnswerItems(LanSession s) {
    final out = <Map<String, dynamic>>[];
    for (final id in s.set.questionIds) {
      final q = _content!.byId[id];
      if (q == null || q.type == QuestionType.essay) continue;
      if (q.type == QuestionType.numeric) {
        final given = s.text[id];
        final ok = q.cancelled || numericMatches(given, q.acceptedAnswers);
        if (ok) continue;
        out.add({
          'questionId': id,
          'questionText': _textOf(q),
          'hasImage': q.imageId != null,
          'options': const <String>[],
          'type': 'numeric',
          'textAnswer': given,
          'isCorrect': false,
          'marks': _marksOf(q),
        });
        continue;
      }
      final shown = s.answers[id];
      final order = s.set.optionOrder[id];
      final correct = q.correctOptions ?? const <int>[];
      // Displayed positions of the right options.
      final count = q.optionCount ?? 0;
      final rightShown = [
        for (var p = 0; p < count; p++)
          if (correct.contains(
            order != null && p < order.length ? order[p] : p,
          ))
            p,
      ];
      final ok = q.cancelled || (shown != null && rightShown.contains(shown));
      if (ok) continue;
      out.add({
        'questionId': id,
        'questionText': _textOf(q),
        'hasImage': q.imageId != null,
        'options': _optionsFor(s, q),
        'selectedOption': shown,
        'correctOptionIndex': rightShown.isEmpty ? null : rightShown.first,
        'extraCorrectOptionIndexes': rightShown.length > 1
            ? rightShown.sublist(1)
            : const <int>[],
        'isCorrect': false,
        'marks': _marksOf(q),
      });
    }
    return out;
  }

  Future<Response> _handleMyCorrections(Request request) async {
    final s = _sessionOf(request);
    if (s == null) return _unauthorized();
    // The exam row can change while the server runs (the teacher toggles the
    // list): re-read it.
    final fresh = await _readExam(_content!.exam.id);
    final show =
        (s.isSubmitted || s.isTimedOut) &&
        (fresh?.showWrongAnswersStudentIds.contains(s.studentId) ?? false);
    return _json({
      'showWrongAnswers': show,
      'answerReview': show ? _wrongAnswerItems(s) : const [],
    });
  }

  // ---- heartbeat, presence, hand, status ------------------------------------

  void _recordTabSwitches(LanSession s, Object? reported) {
    final count = (reported as num?)?.toInt();
    if (count == null || count <= s.tabSwitchCount) return;
    final now = _clock();
    for (var i = s.tabSwitchCount; i < count && i < 500; i++) {
      s.tabSwitches.add(TabEvent(now, 'hidden'));
    }
    _broadcast({
      'event': 'tab_switch_alert',
      'studentId': s.studentId,
      'studentName': s.studentName,
      'switchCount': s.tabSwitchCount,
    });
    s.dirty = true;
    _changed();
  }

  void _setAway(LanSession s, bool away) {
    if (s.isFinished) away = false;
    if (s.isAway == away) return;
    s.isAway = away;
    _broadcast({
      'event': away ? 'student_left' : 'student_returned',
      'studentId': s.studentId,
      'studentName': s.studentName,
      'leftCount': s.tabSwitchCount,
    });
    _changed();
    try {
      onStudentPresenceChanged?.call(
        ExamPresenceNotice(
          examId: _content!.exam.id,
          studentId: s.studentId,
          studentName: s.studentName,
          away: away,
          leftCount: s.tabSwitchCount,
        ),
      );
    } on Object catch (e) {
      debugPrint('[ExamServer] onStudentPresenceChanged failed: $e');
    }
  }

  Future<Response> _handleHeartbeat(Request request) async {
    final s = _sessionOf(request);
    if (s == null) return _unauthorized();
    s.lastHeartbeat = DateTime.now();
    final body = await _readJson(request);
    _recordTabSwitches(s, body['tabSwitchCount']);
    final away = body['away'];
    if (away is bool) _setAway(s, away);
    final lastMessageId = (body['lastMessageId'] as num?)?.toInt() ?? 0;
    final answered = s.handAnswered;
    s.handAnswered = false;
    final remaining = _effectiveRemainingSeconds(s);
    return _json({
      'ok': true,
      'isPaused': _isPaused,
      'remainingSeconds': remaining,
      // Per student: one given extra minutes after time-up keeps working.
      'reviewMode':
          _reviewMode &&
          !(s.status == SnapshotStatus.inProgress && remaining > 0),
      'examStatus': _statusWire,
      'examStarted': _examStarted,
      'blocked': s.isBlocked,
      if (s.isBlocked && s.blockedReason != null)
        'blockedReason': s.blockedReason,
      if (s.forceSubmitted) 'forceSubmitted': true,
      'timeVersion': _timeVersion,
      if (s.handRaisedAt != null) 'handRaised': true,
      if (answered) 'handAnswered': true,
      'messages': [
        for (final m in _messages)
          if (m.id > lastMessageId &&
              (m.studentId == null || m.studentId == s.studentId))
            {'id': m.id, 'text': m.text, 'at': m.at.toIso8601String()},
      ],
    });
  }

  /// Kiosk signals `{"event": "hidden"|"visible"|"multi_window"|"left_app"}`;
  /// the browser page still sends `{away, tabSwitchCount}`.
  Future<Response> _handlePresence(Request request) async {
    final s = _sessionOf(request);
    if (s == null) return _unauthorized();
    final body = await _readJson(request);
    final event = body['event'];
    if (event != null) {
      final now = _clock();
      switch (event) {
        case 'hidden' || 'multi_window' || 'left_app':
          s.tabSwitches.add(TabEvent(now, 'hidden'));
          s.dirty = true;
          _setAway(s, true);
          _broadcast({
            'event': 'tab_switch_alert',
            'studentId': s.studentId,
            'studentName': s.studentName,
            'switchCount': s.tabSwitchCount,
            'kind': event,
          });
        case 'visible':
          s.tabSwitches.add(TabEvent(now, 'visible'));
          s.dirty = true;
          _setAway(s, false);
        default:
          return _json({'error': 'bad_request'}, status: 400);
      }
      _changed();
      return _json({'ok': true});
    }
    _recordTabSwitches(s, body['tabSwitchCount']);
    final away = body['away'];
    if (away is bool) _setAway(s, away);
    return _json({'ok': true});
  }

  Future<Response> _handleRaiseHand(Request request) async {
    final s = _sessionOf(request);
    if (s == null) return _unauthorized();
    if (s.isFinished) return _json({'error': 'not_in_exam'}, status: 403);
    final body = await _readJson(request);
    final raw = (body['note'] as String?)?.trim();
    final note = raw == null || raw.isEmpty
        ? null
        : (raw.length > 200 ? raw.substring(0, 200) : raw);
    final first = s.handRaisedAt == null;
    s.handRaisedAt ??= DateTime.now();
    s.handNote = note ?? s.handNote;
    s.handAnswered = false;
    _broadcast({
      'event': 'hand_raised',
      'studentId': s.studentId,
      'studentName': s.studentName,
      'note': ?note,
    });
    _changed();
    if (first) _needsTeacher(s, 'hand', note);
    return _json({'ok': true});
  }

  Future<Response> _handleStatus(Request request) async {
    final s = _sessionOf(request);
    // The waiting room polls this: it shows the student is still connected.
    if (s != null) s.lastHeartbeat = DateTime.now();
    final token =
        request.url.queryParameters['s'] ??
        (request.headers['Authorization'] ?? '').replaceFirst('Bearer ', '');
    return _json({
      'status': _statusWire,
      'isPaused': _isPaused,
      'remainingSeconds': _remainingTime.inSeconds,
      'studentCount': _sessions.length,
      'examStarted': _examStarted,
      if (s != null) 'validToken': true,
      if (s != null) 'pendingApproval': s.pendingApproval,
      if (s == null && _rejectedTokens.contains(token)) ...{
        'rejected': true,
        'error': 'rejected',
      },
    });
  }
}
