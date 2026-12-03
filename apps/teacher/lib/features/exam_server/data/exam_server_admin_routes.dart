part of 'exam_server.dart';

/// Teacher-side controls, behind `X-Admin-Token` (or `?admin_token=` for the
/// WebSocket). Students share the hotspot with these routes; without the token
/// any of them could end the exam, add time or unblock themselves.
extension _AdminRoutes on ExamServer {
  void _mountAdminRoutes(Router r) {
    r
      ..post('/admin/begin', (Request req) async {
        beginExam();
        return _json({'ok': true});
      })
      ..post('/admin/pause', (Request req) async {
        pause();
        return _json({'ok': true});
      })
      ..post('/admin/resume', (Request req) async {
        resume();
        return _json({'ok': true});
      })
      ..post('/admin/end', (Request req) async {
        // After the answer: ending stops this very server.
        unawaited(Future<void>(endExam));
        return _json({'ok': true});
      })
      ..post('/admin/extend', _adminExtend)
      ..post('/admin/block', (Request req) async {
        final b = await _readJson(req);
        await blockStudent(
          (b['studentId'] as String? ?? '').toLowerCase(),
          b['reason'] as String? ?? 'Blocked by admin',
        );
        return _json({'ok': true});
      })
      ..post('/admin/submit', (Request req) async {
        final b = await _readJson(req);
        await submitStudent((b['studentId'] as String? ?? '').toLowerCase());
        return _json({'ok': true});
      })
      ..post('/admin/unblock', (Request req) async {
        final b = await _readJson(req);
        await unblockStudent(
          (b['studentId'] as String? ?? '').toLowerCase(),
          newQuestions: b['newQuestions'] as bool? ?? false,
        );
        return _json({'ok': true});
      })
      ..post('/admin/allow-reenter', (Request req) async {
        final b = await _readJson(req);
        allowReEnterStudent((b['studentId'] as String? ?? '').toLowerCase());
        return _json({'ok': true});
      })
      ..post('/admin/allow-new-device', (Request req) async {
        final b = await _readJson(req);
        allowNewDevice((b['studentId'] as String? ?? '').toLowerCase());
        return _json({'ok': true});
      })
      ..post('/admin/broadcast', (Request req) async {
        final b = await _readJson(req);
        sendMessageToStudents(
          b['message'] as String? ?? '',
          studentId: (b['studentId'] as String?)?.toLowerCase(),
        );
        return _json({'ok': true});
      })
      ..post('/admin/approve', (Request req) async {
        final b = await _readJson(req);
        approveStudent((b['studentId'] as String? ?? '').toLowerCase());
        return _json({'ok': true});
      })
      ..post('/admin/approve-all', (Request req) async {
        return _json({'ok': true, 'approved': approveAllPending()});
      })
      ..post('/admin/reject', (Request req) async {
        final b = await _readJson(req);
        rejectStudent((b['studentId'] as String? ?? '').toLowerCase());
        return _json({'ok': true});
      })
      ..get('/admin/results', (Request req) async => _json(_adminResults()))
      ..get('/admin/ws', webSocketHandler(_handleAdminSocket));
  }

  Future<Response> _adminExtend(Request req) async {
    final b = await _readJson(req);
    final minutes = (b['minutes'] as num?)?.toInt() ?? 10;
    if (minutes <= 0) return _json({'error': 'bad_request'}, status: 400);
    final id = (b['studentId'] as String?)?.toLowerCase();
    if (id != null && id.isNotEmpty) {
      extendTimeForStudent(id, minutes);
    } else {
      extendTime(minutes);
    }
    return _json({'ok': true});
  }

  /// Live state for a teacher-side client: who is where, with the answers
  /// counted (never graded: the server derives grades).
  Map<String, dynamic> _adminResults() => {
    'results': [
      for (final s in _sessions.values)
        {
          'studentId': s.studentId,
          'studentName': s.studentName,
          'status': s.status.wire,
          'attempt': s.attempt,
          'pendingApproval': s.pendingApproval,
          'answeredCount': s.answeredCount,
          'totalQuestions': s.set.questionIds.length + s.set.bonusIds.length,
          'tabSwitchCount': s.tabSwitchCount,
        },
    ],
  };

  void _handleAdminSocket(WebSocketChannel channel, String? protocol) {
    _adminChannels.add(channel);
    _broadcast({
      'event': 'connected',
      'examStatus': _statusWire,
      'remainingSeconds': _remainingTime.inSeconds,
      'students': [
        for (final s in _sessions.values)
          {
            'studentId': s.studentId,
            'studentName': s.studentName,
            'status': s.status.wire,
            'answeredCount': s.answeredCount,
            'totalQuestions': s.set.questionIds.length + s.set.bonusIds.length,
            'tabSwitchCount': s.tabSwitchCount,
          },
      ],
    });
    channel.stream.listen(
      (_) {},
      onDone: () => _adminChannels.remove(channel),
      onError: (Object _) => _adminChannels.remove(channel),
    );
  }
}
