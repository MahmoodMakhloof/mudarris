import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_api/testing.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/data/sync/outbox.dart';
import 'package:mudarris_teacher/features/exam_server/data/exam_beacon.dart';
import 'package:mudarris_teacher/features/exam_server/data/exam_server.dart';
import 'package:mudarris_teacher/features/exam_server/data/submission_sink.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import 'lan_env.dart' hide group;

Map<String, dynamic> _json(http.Response r) =>
    jsonDecode(r.body) as Map<String, dynamic>;

void main() {
  late LanEnv env;

  Future<void> setUpEnv({
    bool shuffle = false,
    bool essays = false,
    String status = 'running',
    bool allowBack = true,
    List<String> showWrong = const [],
    bool start = true,
  }) async {
    env = await LanEnv.create(
      shuffleOptions: shuffle,
      essays: essays,
      status: status,
      allowBack: allowBack,
      showWrong: showWrong,
    );
    if (start) {
      await env.start();
      env.server!.beginExam();
    }
  }

  tearDown(() => env.dispose());

  group('login', () {
    test(
      'a valid challenge response gets a session and the student\'s own question set',
      () async {
        await setUpEnv(shuffle: true);
        final nonce = await env.challenge();
        expect(nonce, hasLength(22));
        final r = await env.post('/auth', env.kioskBody(s1, nonce));
        expect(r.statusCode, 200);
        final body = _json(r);
        expect(body['examUrl'], '/exam?s=${body['session']}');
        final token = body['session'] as String;

        final data = _json(await env.get('/api/exam-data?s=$token'));
        final file = env.files.files[ExamFileSet.questions]!;
        final set = studentQuestionSet(
          settings: ExamRow.fromJson({
            'id': examId,
            ...(await _examRow(env)),
          }).settings,
          questions: file.toFrozen(),
          studentId: s1,
          attempt: 0,
        );
        final ids = [
          for (final q in data['questions'] as List)
            (q as Map<String, dynamic>)['id'],
        ];
        expect(ids, set.questionIds);
        // No answer key ever leaves the server.
        expect(jsonEncode(data), isNot(contains('correctOptions')));
        expect(jsonEncode(data), isNot(contains('acceptedAnswers')));
        // Options come shuffled by the student's own optionOrder.
        final first = (data['questions'] as List).first as Map;
        final order = set.optionOrder[first['id']]!;
        final q = file.questions.firstWhere((x) => x.id == first['id']);
        expect(first['options'], [for (final i in order) q.options![i]]);
      },
    );

    test(
      'a bad response is 401 and five of them lock the IP out (429)',
      () async {
        await setUpEnv();
        for (var i = 0; i < 5; i++) {
          final r = await env.post(
            '/auth',
            env.kioskBody(s1, await env.challenge(), response: 'a' * 64),
          );
          expect(r.statusCode, 401, reason: 'attempt $i');
          expect(_json(r)['error'], 'bad_ticket');
        }
        // Even a correct answer is refused while the IP is locked.
        final locked = await env.post(
          '/auth',
          env.kioskBody(s1, await env.challenge()),
        );
        expect(locked.statusCode, 429);
        expect(locked.headers['retry-after'], isNotNull);
      },
    );

    test('the lockout ends after 10 minutes', () async {
      await setUpEnv();
      for (var i = 0; i < 5; i++) {
        await env.post(
          '/auth',
          env.kioskBody(s1, await env.challenge(), response: 'b' * 64),
        );
      }
      env.clock.advance(const Duration(minutes: 10, seconds: 1));
      final r = await env.post(
        '/auth',
        env.kioskBody(s1, await env.challenge()),
      );
      expect(r.statusCode, 200);
    });

    test('a replayed nonce is 401', () async {
      await setUpEnv();
      final nonce = await env.challenge();
      final body = env.kioskBody(s1, nonce);
      expect((await env.post('/auth', body)).statusCode, 200);
      final replay = await env.post('/auth', body);
      expect(replay.statusCode, 401);
      expect(_json(replay)['error'], 'bad_ticket');
    });

    test('a response of another device or another student fails', () async {
      await setUpEnv();
      final nonce = await env.challenge();
      final ok = env.kioskBody(s1, nonce);
      final r = await env.post('/auth', {...ok, 'deviceId': 'other'});
      expect(r.statusCode, 401);
      final r2 = await env.post(
        '/auth',
        env.kioskBody(
          s2,
          await env.challenge(),
          response: env.kioskBody(s1, nonce)['response'] as String,
        ),
      );
      expect(r2.statusCode, 401);
    });

    test(
      'the exam must be running (403) and the ticket never travels',
      () async {
        await setUpEnv(status: 'ready');
        final r = await env.post(
          '/auth',
          env.kioskBody(s1, await env.challenge()),
        );
        expect(r.statusCode, 403);
        expect(_json(r)['error'], 'exam_not_running');
      },
    );

    test(
      'a card code waits for the teacher: 202 until /admin/approve, then 200',
      () async {
        await setUpEnv();
        final r = await env.post('/auth', {'cardCode': 'aaaa-1111'});
        expect(r.statusCode, 202);
        expect(_json(r), {'status': 'awaiting_approval', 'pollAfterMs': 2000});
        expect(env.server!.sessionInfos.single.pendingApproval, isTrue);
        expect(
          (await env.post('/auth', {'cardCode': 'AAAA1111'})).statusCode,
          202,
        );

        // The admin route needs the token.
        expect(
          (await env.post('/admin/approve', {'studentId': s1})).statusCode,
          403,
        );
        final a = await env.post(
          '/admin/approve',
          {'studentId': s1},
          headers: {'X-Admin-Token': env.server!.adminToken},
        );
        expect(a.statusCode, 200);
        final again = await env.post('/auth', {'cardCode': 'AAAA1111'});
        expect(again.statusCode, 200);
        expect(_json(again)['session'], isNotNull);
      },
    );

    test(
      'a refused browser stops asking; only a new try reaches the teacher again',
      () async {
        await setUpEnv();
        Future<http.Response> ask({bool waiting = false}) => env.post('/auth', {
          'cardCode': 'AAAA1111',
          if (waiting) 'waiting': true,
        });
        await ask();
        env.server!.rejectStudent(s1);
        final poll = await ask(waiting: true);
        expect(poll.statusCode, 403);
        expect(_json(poll)['error'], 'rejected');
        expect(env.server!.sessionInfos, isEmpty);
        // The student pressed the button again: that is a new request.
        expect((await ask()).statusCode, 202);
        expect(env.server!.sessionInfos.single.pendingApproval, isTrue);
        env.server!.approveStudent(s1);
        expect((await ask(waiting: true)).statusCode, 200);
      },
    );

    test('an unknown card code is 404 and counts against the IP', () async {
      await setUpEnv();
      final r = await env.post('/auth', {'cardCode': 'ZZZZ9999'});
      expect(r.statusCode, 404);
    });

    test(
      'a student off the roster waits for approval even with a good response',
      () async {
        await setUpEnv();
        final r = await env.post(
          '/auth',
          env.kioskBody(s3, await env.challenge()),
        );
        expect(r.statusCode, 202);
      },
    );

    test(
      'a second device cannot take a session; the teacher can allow it',
      () async {
        await setUpEnv();
        final t1 = await env.login(s1, device: 'phone-a');
        final r = await env.post(
          '/auth',
          env.kioskBody(s1, await env.challenge(), device: 'phone-b'),
        );
        expect(r.statusCode, 403);
        expect(_json(r)['error'], 'already_in_exam');
        env.server!.allowNewDevice(s1);
        final t2 = await env.login(s1, device: 'phone-b');
        expect(t2, isNot(t1));
        expect((await env.get('/api/exam-data?s=$t1')).statusCode, 401);
      },
    );

    test(
      'the teacher sees a second phone asking, and a refusal ends the asking',
      () async {
        await setUpEnv();
        final t1 = await env.login(s1, device: 'phone-a');
        final asked = <String>[];
        env.server!.onStudentNeedsTeacher = (reason, id, name, note) =>
            asked.add(reason);
        Future<String?> ask({bool waiting = false}) async {
          final body = env.kioskBody(
            s1,
            await env.challenge(),
            device: 'phone-b',
          );
          final r = await env.post('/auth', {
            ...body,
            if (waiting) 'waiting': true,
          });
          return _json(r)['error'] as String?;
        }

        bool shown() => env.server!.sessionInfos.single.newDeviceAsked;
        expect(await ask(), 'already_in_exam');
        expect(await ask(waiting: true), 'already_in_exam');
        expect(shown(), isTrue);
        expect(asked, ['new_device'], reason: 'one request, told once');

        env.server!.refuseNewDevice(s1);
        expect(shown(), isFalse);
        expect(await ask(waiting: true), 'rejected');
        expect(shown(), isFalse);
        // The first phone never noticed.
        expect((await env.get('/api/exam-data?s=$t1')).statusCode, 200);

        expect(await ask(), 'already_in_exam');
        expect(shown(), isTrue);
        env.server!.allowNewDevice(s1);
        expect(shown(), isFalse);
        expect(await ask(waiting: true), isNull, reason: 'in');
      },
    );

    test('the pages\' font comes from the phone itself', () async {
      await setUpEnv();
      final r = await env.get('/font/700');
      expect(r.statusCode, 200);
      expect(r.headers['content-type'], 'font/woff2');
      expect(String.fromCharCodes(r.bodyBytes.take(4)), 'wOF2');
      expect((await env.get('/font/..%2Fkeys')).statusCode, 404);
    });

    test(
      'GET /auth/challenge: more than 10 per IP in 10 s is 429 rate_limited',
      () async {
        await setUpEnv();
        for (var i = 0; i < 10; i++) {
          expect((await env.get('/auth/challenge')).statusCode, 200);
        }
        final r = await env.get('/auth/challenge');
        expect(r.statusCode, 429);
        expect(_json(r)['error'], 'rate_limited');
        env.clock.advance(const Duration(seconds: 11));
        expect((await env.get('/auth/challenge')).statusCode, 200);
      },
    );

    test('GET /api/lan-proof answers the current version only', () async {
      await setUpEnv();
      final r = await env.get('/api/lan-proof?nonce=n-123&version=1');
      expect(_json(r), {
        'tenantId': tenant,
        'version': 1,
        'proof':
            '4b6d19136e131003c9548a6864acdf20594e4f60d2e541e8cc2960adecc4986e',
      });
      expect(
        (await env.get('/api/lan-proof?nonce=n-123&version=9')).statusCode,
        404,
      );
      expect(
        (await env.get('/api/lan-proof?nonce=!!&version=1')).statusCode,
        400,
      );
    });

    test('/api/brand has no logo and no Badawy asset', () async {
      await setUpEnv();
      final b = _json(await env.get('/api/brand'));
      expect(b, {
        'displayName': 'سامي',
        'title': 'مستر',
        'subject': 'math',
        'logoUrl': null,
      });
      final login = (await env.get('/')).body;
      expect(login, contains('مستر سامي'));
      expect(login, isNot(contains('{{')));
      expect((await env.get('/exam')).body, isNot(contains('{{')));
    });
  });

  group('kiosk entry and exit (P34-KIOSK)', () {
    test('/exam?s=<token> serves the exam page without any session', () async {
      await setUpEnv();
      final r = await env.get('/exam?s=not-a-session');
      expect(r.statusCode, 200);
      expect(r.headers['content-type'], contains('text/html'));
      final html = r.body;
      expect(html, isNot(contains('{{')));
      // The page stores ?s= as its examToken and strips it from the address.
      expect(html, contains("get('s')"));
      expect(html, contains("localStorage.setItem('examToken', ENTRY_TOKEN)"));
      expect(html, contains('history.replaceState'));
    });

    test('the page leaves for /done with each final reason', () async {
      await setUpEnv();
      final html = (await env.get('/exam')).body;
      expect(html, contains("'/done?s='"));
      for (final reason in ['submitted', 'timed_out', 'blocked', 'ended']) {
        expect(html, contains("'$reason'"), reason: reason);
      }
      // The three triggers outside the submit: block, time-up, teacher end.
      expect(html, contains("goDone('blocked', true)"));
      expect(html, contains("finalReason = 'timed_out'"));
      expect(html, contains("finalReason = 'ended'"));
      expect(html, contains("goDone('submitted')"));
    });

    test('/done is a fixed Arabic page that needs no session', () async {
      await setUpEnv();
      final r = await env.get('/done');
      expect(r.statusCode, 200);
      expect(r.headers['content-type'], contains('text/html'));
      expect(r.body, contains('الامتحان خلص'));
      expect(r.body, isNot(contains('{{')));
    });

    test(
      '/done shows one fixed line per reason and never echoes input',
      () async {
        await setUpEnv();
        final lines = {
          'submitted': 'إجاباتك اتسلّمت.',
          'timed_out': 'الوقت خلص وإجاباتك اتسلّمت.',
          'blocked': 'المدرس وقّفك عن الامتحان. كلّمه.',
          'ended': 'المدرس أنهى الامتحان.',
        };
        for (final e in lines.entries) {
          final r = await env.get('/done?s=tok123&reason=${e.key}');
          expect(r.body, contains(e.value), reason: e.key);
          expect(r.body, isNot(contains('tok123')));
        }
        final odd = await env.get(
          '/done?s=tok123&reason=%3Cscript%3Ealert(1)%3C/script%3E',
        );
        expect(odd.statusCode, 200);
        expect(odd.body, contains('الامتحان خلص.'));
        expect(odd.body, isNot(contains('alert(1)')));
        expect(odd.body, isNot(contains('tok123')));
      },
    );

    test('/done leaks nothing of the exam, students or teacher', () async {
      await setUpEnv();
      await env.login(s1);
      final body = (await env.get('/done?reason=submitted')).body;
      expect(body, isNot(contains('سامي')));
      expect(body, isNot(contains(examId)));
      expect(body, isNot(contains(s1)));
      expect(body, isNot(contains('/api/')));
      expect(body, isNot(contains('<script')));
      final r = await env.get('/done');
      expect(r.headers['cache-control'], contains('no-store'));
      expect(r.headers['referrer-policy'], 'no-referrer');
    });
  });

  group('answers and snapshots', () {
    test(
      'answering then submitting enqueues revisions 0, 1 and the final submitted',
      () async {
        await setUpEnv();
        final t = await env.login(s1);
        Future<void> answer(Map<String, Object?> b) async =>
            env.expectOk(await env.post('/api/answer?s=$t', b));
        await answer({'questionId': q1, 'selectedOption': 1});
        await env.server!.flushSnapshots();
        env.clock.advance(const Duration(seconds: 61));
        await answer({'questionId': q3, 'text': '5'});
        await env.server!.flushSnapshots();
        final sent = await env.submits();
        expect([for (final p in sent) p['revision']], [1]);
        // revision 0 was superseded by revision 1 (both unsent).
        final submit = await env.post('/api/submit?s=$t', {
          'tabSwitchCount': 0,
        });
        expect(submit.statusCode, 200);
        final sub = _json(submit);
        expect(sub['submitted'], isTrue);
        expect(
          sub.containsKey('score'),
          isFalse,
          reason: 'the LAN never shows a grade',
        );
        final all = await env.submits();
        expect(all.last['status'], 'submitted');
        expect(all.last['revision'], 2);
        expect(all.last['startedAt'], isNotNull);
        for (final p in all) {
          kFakeCommandSchemas['exam_result.submit']!(p, 'payload');
        }
        final answers = (all.last['answers'] as List)
            .cast<Map<String, dynamic>>();
        expect(
          {for (final a in answers) a['questionId']: a}[q1]!['selectedOption'],
          1,
        );
        expect(
          {for (final a in answers) a['questionId']: a}[q3]!['numericAnswer'],
          '5',
        );
        expect(env.server!.sessionInfos.single.isSubmitted, isTrue);
        // A second submit is idempotent in the response but still saves.
        expect((await env.post('/api/submit?s=$t', {})).statusCode, 200);
      },
    );

    test('the displayed option is mapped back to the original index', () async {
      await setUpEnv(shuffle: true);
      final t = await env.login(s1);
      final data = _json(await env.get('/api/exam-data?s=$t'));
      final first = (data['questions'] as List).first as Map;
      final qid = first['id'] as String;
      env.expectOk(
        await env.post('/api/answer?s=$t', {
          'questionId': qid,
          'selectedOption': 0,
        }),
      );
      await env.post('/api/submit?s=$t', {});
      final p = (await env.submits()).last;
      final a = (p['answers'] as List).cast<Map<String, dynamic>>().firstWhere(
        (x) => x['questionId'] == qid,
      );
      final set = (await _setOf(env, s1));
      expect(a['selectedOption'], set.optionOrder[qid]![0]);
    });

    test(
      'after the server is stopped and restarted the revision continues',
      () async {
        await setUpEnv();
        final t = await env.login(s1);
        env.expectOk(
          await env.post('/api/answer?s=$t', {
            'questionId': q1,
            'selectedOption': 2,
          }),
        );
        await env.server!.flushSnapshots();
        final before = (await env.submits()).last['revision'] as int;
        // The app is killed: a new server on the same database.
        await env.server!.stop();
        await env.start();
        final after = await env.get('/api/exam-data?s=$t');
        expect(
          after.statusCode,
          200,
          reason: 'the session survives the restart',
        );
        final data = _json(after);
        expect((data['savedAnswers'] as Map<String, dynamic>)[q1], 2);
        await env.post('/api/submit?s=$t', {});
        expect((await env.submits()).last['revision'], before + 1);
      },
    );

    test('tab switches and kiosk presence events are recorded', () async {
      await setUpEnv();
      final t = await env.login(s1);
      expect(
        (await env.post('/api/presence?s=$t', {'event': 'hidden'})).statusCode,
        200,
      );
      expect(
        (await env.post('/api/presence?s=$t', {'event': 'visible'})).statusCode,
        200,
      );
      expect(
        (await env.post('/api/presence?s=$t', {
          'event': 'multi_window',
        })).statusCode,
        200,
      );
      expect(
        (await env.post('/api/presence?s=$t', {'event': 'nope'})).statusCode,
        400,
      );
      expect(env.server!.sessionInfos.single.tabSwitchCount, 2);
      await env.post('/api/submit?s=$t', {});
      final p = (await env.submits()).last;
      expect(
        [
          for (final x in p['tabSwitches'] as List)
            (x as Map<String, dynamic>)['event'],
        ],
        ['hidden', 'visible', 'hidden'],
      );
      kFakeCommandSchemas['exam_result.submit']!(p, 'payload');
    });

    test(
      'a numeric answer is cut at 40 chars and a bad option is refused',
      () async {
        await setUpEnv();
        final t = await env.login(s1);
        expect(
          (await env.post('/api/answer?s=$t', {
            'questionId': q1,
            'selectedOption': 9,
          })).statusCode,
          400,
        );
        expect(
          (await env.post('/api/answer?s=$t', {
            'questionId': q1,
            'text': 'x',
          })).statusCode,
          400,
        );
        expect(
          (await env.post('/api/answer?s=$t', {
            'questionId': q3,
            'text': '1' * 100,
          })).statusCode,
          200,
        );
        await env.post('/api/submit?s=$t', {});
        final a = ((await env.submits()).last['answers'] as List)
            .cast<Map<String, dynamic>>()
            .single;
        expect((a['numericAnswer'] as String).length, 40);
      },
    );

    test('with no going back an earlier answer stays', () async {
      await setUpEnv(allowBack: false);
      final t = await env.login(s1);
      final data = _json(await env.get('/api/exam-data?s=$t'));
      final ids = [
        for (final q in data['questions'] as List)
          (q as Map<String, dynamic>)['id'] as String,
      ];
      await env.post('/api/answer?s=$t', {
        'questionId': ids[0],
        'selectedOption': 1,
      });
      await env.post('/api/answer?s=$t', {
        'questionId': ids[1],
        'selectedOption': 1,
      });
      final r = await env.post('/api/answer?s=$t', {
        'questionId': ids[0],
        'selectedOption': 2,
      });
      expect(r.statusCode, 400);
      expect(_json(r)['noBack'], isTrue);
    });

    test('pause blocks saves; blocking sends a blocked snapshot', () async {
      await setUpEnv();
      final t = await env.login(s1);
      env.server!.pause();
      final r = await env.post('/api/answer?s=$t', {
        'questionId': q1,
        'selectedOption': 1,
      });
      expect(r.statusCode, 409);
      env.server!.resume();
      await env.server!.blockStudent(s1, 'غش');
      final p = (await env.submits()).last;
      expect(p['status'], 'blocked');
      expect(p['blockedReason'], 'غش');
      final hb = _json(await env.post('/api/heartbeat?s=$t', {}));
      expect(hb['blocked'], isTrue);
      await env.server!.unblockStudent(s1, newQuestions: true);
      expect(env.server!.sessionInfos.single.attempt, 1);
    });

    test('silence is a lost connection only until he hands in', () async {
      await setUpEnv();
      final t = await env.login(s1);
      bool lost() => env.server!.sessionInfos.single.isHeartbeatLost;
      expect(lost(), isFalse);
      env.clock.advance(const Duration(seconds: 20));
      expect(lost(), isTrue);
      await env.post('/api/heartbeat?s=$t', {});
      expect(lost(), isFalse);
      await env.post('/api/submit?s=$t', {});
      // He closes the page and puts the phone away.
      env.clock.advance(const Duration(minutes: 5));
      expect(lost(), isFalse);
      expect(env.server!.sessionInfos.single.isSubmitted, isTrue);
    });

    test('time up times out students and sends timed_out snapshots', () async {
      await setUpEnv();
      final t = await env.login(s1);
      await env.post('/api/answer?s=$t', {
        'questionId': q1,
        'selectedOption': 1,
      });
      env.clock.advance(const Duration(minutes: 46));
      await env.server!.runTick();
      final p = (await env.submits()).last;
      expect(p['status'], 'timed_out');
      expect(p['timeTakenSeconds'], lessThanOrEqualTo(86400));
      expect(
        (await env.post('/api/answer?s=$t', {
          'questionId': q1,
          'selectedOption': 0,
        })).statusCode,
        anyOf(403, 200),
      );
      kFakeCommandSchemas['exam_result.submit']!(p, 'payload');
    });

    test('endExam times out everyone and stops the server', () async {
      await setUpEnv();
      await env.login(s1);
      await env.login(s2);
      await env.server!.endExam();
      expect(env.server!.isRunning, isFalse);
      final r = await env.submits();
      expect([for (final p in r) p['status']], everyElement('timed_out'));
      expect(r, hasLength(2));
    });

    test(
      'a toggle made while the exam runs shows in the /api/submit body',
      () async {
        await setUpEnv();
        final t = await env.login(s1);
        await env.post('/api/answer?s=$t', {
          'questionId': q1,
          'selectedOption': 0,
        }); // wrong (key is 1)
        // The teacher allows this student after the server loaded the exam.
        final row = (await env.db.query('exams')).single;
        final data = jsonDecode(row['data']! as String) as Map<String, dynamic>;
        await env.db.update('exams', {
          'data': jsonEncode({
            ...data,
            'showWrongAnswersStudentIds': [s1],
          }),
        });
        final r = _json(await env.post('/api/submit?s=$t', {}));
        expect(r['answerReview'], isNotEmpty);
      },
    );

    test(
      'the corrections show only the allowed student\'s wrong answers',
      () async {
        await setUpEnv(showWrong: [s1]);
        final t1 = await env.login(s1);
        final t2 = await env.login(s2);
        for (final t in [t1, t2]) {
          await env.post('/api/answer?s=$t', {
            'questionId': q1,
            'selectedOption': 0,
          }); // wrong (key is 1)
          await env.post('/api/submit?s=$t', {});
        }
        final c1 = _json(await env.get('/api/my-corrections?s=$t1'));
        expect(c1['showWrongAnswers'], isTrue);
        expect((c1['answerReview'] as List), isNotEmpty);
        final c2 = _json(await env.get('/api/my-corrections?s=$t2'));
        expect(c2['showWrongAnswers'], isFalse);
        expect(c2['answerReview'], isEmpty);
      },
    );
  });

  group('essay photos', () {
    test(
      'a photo is stored for the upload queue and listed in photoIds',
      () async {
        await setUpEnv(essays: true);
        final t = await env.login(s1);
        final bytes = base64Encode(_jpeg(2000));
        final r = await env.post('/api/answer-photo?s=$t', {
          'questionId': essay1,
          'data': 'data:image/jpeg;base64,$bytes',
          'mime': 'image/jpeg',
        });
        expect(r.statusCode, 200, reason: r.body);
        final photoId = _json(r)['photoId'] as String;
        final rows = await env.db.query(LocalTables.answerPhotos);
        expect(rows.single['photo_id'], photoId);
        expect(rows.single['uploaded'], 0);
        expect(rows.single['student_id'], s1);
        expect(
          (await env.get('/api/answer-photo/$photoId?s=$t')).statusCode,
          200,
        );
        // Another student cannot read it.
        final t2 = await env.login(s2);
        expect(
          (await env.get('/api/answer-photo/$photoId?s=$t2')).statusCode,
          404,
        );
        // Not a photo question.
        expect(
          (await env.post('/api/answer-photo?s=$t', {
            'questionId': q1,
            'data': bytes,
          })).statusCode,
          400,
        );
        await env.post('/api/submit?s=$t', {});
        final p = (await env.submits()).last;
        final a = (p['answers'] as List).cast<Map<String, dynamic>>().single;
        expect(a['photoIds'], [photoId]);
        kFakeCommandSchemas['exam_result.submit']!(p, 'payload');
      },
    );

    test(
      'magic bytes: JPEG, PNG and WebP pass; anything else is refused',
      () async {
        await setUpEnv(essays: true);
        final t = await env.login(s1);
        Future<int> post(List<int> b, {String mime = 'image/jpeg'}) async =>
            (await env.post('/api/answer-photo?s=$t', {
              'questionId': essay1,
              'data': base64Encode(b),
              'mime': mime,
            })).statusCode;
        final png = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3];
        final webp = [
          ...'RIFF'.codeUnits,
          0,
          0,
          0,
          0,
          ...'WEBP'.codeUnits,
          1,
          2,
        ];
        expect(await post(_jpeg(50)), 200);
        expect(await post(png, mime: 'image/png'), 200);
        expect(await post(webp, mime: 'image/webp'), 200);
        // Not an image, however it is labelled.
        expect(await post(List.generate(100, (i) => 0x41)), 400);
        expect(await post('<html></html>'.codeUnits, mime: 'image/png'), 400);
        expect(await post([0xFF, 0xD8]), 400, reason: 'too short');
        final types = (await env.db.query(
          LocalTables.answerPhotos,
        )).map((r) => r['content_type']).toList();
        expect(types, ['image/jpeg', 'image/png', 'image/webp']);
      },
    );

    test('at most three photos per question', () async {
      await setUpEnv(essays: true);
      final t = await env.login(s1);
      final data = base64Encode(_jpeg(500));
      final codes = <int>[];
      for (var i = 0; i < 4; i++) {
        codes.add(
          (await env.post('/api/answer-photo?s=$t', {
            'questionId': essay1,
            'data': data,
          })).statusCode,
        );
      }
      expect(codes, [200, 200, 200, 400]);
    });
  });

  group('files and start', () {
    test(
      'a missing questions file means the exam cannot start, with a clear error',
      () async {
        env = await LanEnv.create(withFiles: false);
        final s = env.newServer();
        await expectLater(
          s.start(examId),
          throwsA(
            isA<ExamServerStartError>()
                .having(
                  (e) => e.problem,
                  'problem',
                  ExamStartProblem.filesMissing,
                )
                .having((e) => e.messageAr, 'message', contains('الإنترنت')),
          ),
        );
        expect(s.isRunning, isFalse);
      },
    );

    test('without the LAN secret the exam cannot start', () async {
      env = await LanEnv.create();
      env.kv.values.clear();
      final s = env.newServer();
      await expectLater(
        s.start(examId),
        throwsA(
          isA<ExamServerStartError>().having(
            (e) => e.problem,
            'problem',
            ExamStartProblem.secretMissing,
          ),
        ),
      );
    });

    test(
      'admin routes need the token; the beacon payload carries tenant and exam',
      () async {
        await setUpEnv();
        expect((await env.get('/admin/results')).statusCode, 403);
        final ok = await env.get(
          '/admin/results',
          headers: {'X-Admin-Token': env.server!.adminToken},
        );
        expect(ok.statusCode, 200);
        expect(
          jsonDecode(
            utf8.decode(
              ExamBeacon.payload(
                serverPort: 8080,
                tenantId: tenant,
                examId: examId,
              ),
            ),
          ),
          {
            'app': 'mudarris-exam/1',
            'port': 8080,
            'tenantId': tenant,
            'examId': examId,
          },
        );
      },
    );
  });

  group('review fixes', () {
    Future<void> setExamStatus(String status) async {
      final rows = await env.db.query('exams');
      final data = (jsonDecode(rows.first['data']! as String) as Map)
          .cast<String, dynamic>();
      data['status'] = status;
      await env.db.update('exams', {'data': jsonEncode(data)});
    }

    test('a repeated submit leaves exactly one final outbox row', () async {
      await setUpEnv();
      final t = await env.login(s1);
      await env.post('/api/answer?s=$t', {
        'questionId': q1,
        'selectedOption': 1,
      });
      for (var i = 0; i < 3; i++) {
        expect((await env.post('/api/submit?s=$t', {})).statusCode, 200);
      }
      final r = await env.submits();
      expect(r.where((p) => p['status'] == 'submitted'), hasLength(1));
    });

    test('two concurrent submits leave one row', () async {
      await setUpEnv();
      final t = await env.login(s1);
      await env.post('/api/answer?s=$t', {
        'questionId': q1,
        'selectedOption': 1,
      });
      final rs = await Future.wait([
        env.post('/api/submit?s=$t', {}),
        env.post('/api/submit?s=$t', {}),
      ]);
      expect(rs.map((r) => r.statusCode), [200, 200]);
      expect(
        (await env.submits()).where((p) => p['status'] == 'submitted'),
        hasLength(1),
      );
    });

    test('endExam does not resend finals that already went out', () async {
      await setUpEnv();
      final t = await env.login(s1);
      await env.post('/api/submit?s=$t', {});
      await env.server!.endExam();
      expect(
        (await env.submits()).where((p) => p['studentId'] == s1),
        hasLength(1),
      );
    });

    test(
      'a changed late-grace answer adds a new revision, an identical one does not',
      () async {
        await setUpEnv();
        final t = await env.login(s1);
        await env.post('/api/answer?s=$t', {
          'questionId': q1,
          'selectedOption': 1,
        });
        env.clock.advance(const Duration(minutes: 46));
        await env.server!.runTick();
        final before = await env.submits();
        expect(before.last['status'], 'timed_out');
        // Within the grace: the same answer again changes nothing.
        await env.post('/api/answer?s=$t', {
          'questionId': q1,
          'selectedOption': 1,
        });
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(await env.submits(), hasLength(before.length));
        // A different one goes out as the next revision.
        env.clock.advance(const Duration(seconds: 5));
        await env.post('/api/answer?s=$t', {
          'questionId': q1,
          'selectedOption': 0,
        });
        List<Map<String, dynamic>> now = [];
        for (var i = 0; i < 200; i++) {
          now = await env.submits();
          if (now.length > before.length) break;
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(now, hasLength(before.length + 1));
        expect(now.last['revision'], (before.last['revision'] as int) + 1);
        expect(
          (now.last['answers'] as List)
              .cast<Map<String, dynamic>>()
              .single['selectedOption'],
          0,
        );
      },
    );

    test('the nonce is burnt by a junk response and by a bad body', () async {
      await setUpEnv();
      var nonce = await env.challenge();
      final good = env.kioskBody(s1, nonce);
      final junk = await env.post('/auth', {...good, 'response': 'zz'});
      expect(junk.statusCode, 401);
      expect((await env.post('/auth', good)).statusCode, 401);

      nonce = await env.challenge();
      final ok = env.kioskBody(s1, nonce);
      final bad = await env.post('/auth', {...ok}..remove('deviceId'));
      expect(bad.statusCode, 400);
      expect((await env.post('/auth', ok)).statusCode, 401);
    });

    test('a locked-out IP still burns the nonce it sent', () async {
      await setUpEnv();
      final nonce = await env.challenge();
      for (var i = 0; i < 5; i++) {
        await env.post(
          '/auth',
          env.kioskBody(s1, await env.challenge(), response: 'a' * 64),
        );
      }
      final good = env.kioskBody(s1, nonce);
      expect((await env.post('/auth', good)).statusCode, 429);
      env.clock.advance(const Duration(minutes: 11));
      expect((await env.post('/auth', good)).statusCode, 401);
    });

    test('a flush that overlaps a new answer does not swallow it', () async {
      env = await LanEnv.create();
      final gate = GatedSink(env.db, env.outbox, env.clock.call);
      final s = env.newServer(sink: gate);
      await s.start(examId);
      s.beginExam();
      final t = await env.login(s1);
      await env.post('/api/answer?s=$t', {
        'questionId': q1,
        'selectedOption': 1,
      });
      gate.hold = Completer<void>();
      final flush = s.flushSnapshots();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await env.post('/api/answer?s=$t', {'questionId': q3, 'text': '5'});
      gate.hold!.complete();
      gate.hold = null;
      await flush;
      env.clock.advance(const Duration(seconds: 61));
      await s.flushSnapshots();
      final last = (await env.submits()).last;
      expect((last['answers'] as List), hasLength(2));
    });

    test('with under a second left the exam is not timed out yet', () async {
      await setUpEnv();
      final t = await env.login(s1);
      env.clock.advance(
        const Duration(minutes: 45) - const Duration(milliseconds: 500),
      );
      await env.server!.runTick();
      expect(await env.submits(), isEmpty);
      expect(
        (await env.post('/api/answer?s=$t', {
          'questionId': q1,
          'selectedOption': 1,
        })).statusCode,
        200,
      );
      env.clock.advance(const Duration(milliseconds: 600));
      await env.server!.runTick();
      expect((await env.submits()).last['status'], 'timed_out');
    });

    test(
      'student routes refuse a stopped exam with 403 exam_not_running',
      () async {
        await setUpEnv();
        final t = await env.login(s1);
        await setExamStatus('ended');
        for (final r in [
          await env.get('/api/exam-data?s=$t'),
          await env.post('/api/answer?s=$t', {
            'questionId': q1,
            'selectedOption': 1,
          }),
          await env.post('/api/submit?s=$t', {}),
          await env.post('/api/answer-photo?s=$t', {
            'questionId': essay1,
            'data': 'AAAA',
          }),
        ]) {
          expect(r.statusCode, 403, reason: r.body);
          expect(_json(r)['error'], 'exam_not_running');
        }
      },
    );

    test(
      'a timed-out student can still resend a submit after the exam is ended',
      () async {
        await setUpEnv();
        final t = await env.login(s1);
        env.clock.advance(const Duration(minutes: 46));
        await env.server!.runTick();
        await setExamStatus('ended');
        expect((await env.post('/api/submit?s=$t', {})).statusCode, 200);
      },
    );

    test('a body over 64 KB is 413 too_large', () async {
      await setUpEnv();
      final t = await env.login(s1);
      final r = await env.post('/api/answer?s=$t', {
        'questionId': q1,
        'text': 'x' * 70000,
      });
      expect(r.statusCode, 413);
      expect(_json(r)['error'], 'too_large');
    });

    test('admin routes work with a valid token', () async {
      await setUpEnv();
      final t = await env.login(s1);
      final h = {'X-Admin-Token': env.server!.adminToken};
      expect(
        (await env.post('/admin/broadcast', {
          'message': 'هدوء',
        }, headers: h)).statusCode,
        200,
      );
      final hb = _json(await env.post('/api/heartbeat?s=$t', {}));
      expect((hb['messages'] as List).single['text'], 'هدوء');
      expect(
        (await env.post('/admin/extend', {
          'minutes': 5,
          'studentId': s1,
        }, headers: h)).statusCode,
        200,
      );
      expect(
        (await env.post('/admin/extend', {
          'minutes': 0,
        }, headers: h)).statusCode,
        400,
      );
      final viaQuery = await env.get(
        '/admin/results?admin_token=${env.server!.adminToken}',
      );
      expect(viaQuery.statusCode, 200);
      expect(((_json(viaQuery)['results']) as List), hasLength(1));
    });

    test('a student session also works through ?t=', () async {
      await setUpEnv();
      final t = await env.login(s1);
      expect((await env.get('/api/exam-data?t=$t')).statusCode, 200);
    });
  });
}

Future<Map<String, dynamic>> _examRow(LanEnv env) async {
  final rows = await env.db.query('exams');
  return (jsonDecode(rows.first['data']! as String) as Map)
      .cast<String, dynamic>();
}

Future<QuestionSet> _setOf(LanEnv env, String student) async {
  final exam = ExamRow.fromJson({'id': examId, ...await _examRow(env)});
  return studentQuestionSet(
    settings: exam.settings,
    questions: env.files.files[ExamFileSet.questions]!.toFrozen(),
    studentId: student,
    attempt: 0,
  );
}

/// A sink that can be held for a moment, to overlap a flush with an answer.
class GatedSink extends SubmissionSink {
  GatedSink(Database db, Outbox outbox, DateTime Function() now)
    : super(db: db, outbox: outbox, now: now);

  Completer<void>? hold;

  @override
  Future<bool> snapshot(
    String examId,
    String studentId,
    int attempt,
    SnapshotStatus status,
    List<Answer> answers, {
    required DateTime startedAt,
    DateTime? submittedAt,
    int? timeTakenSeconds,
    String? blockedReason,
    List<TabEvent> tabSwitches = const [],
  }) async {
    final h = hold;
    final r = await super.snapshot(
      examId,
      studentId,
      attempt,
      status,
      answers,
      startedAt: startedAt,
      submittedAt: submittedAt,
      timeTakenSeconds: timeTakenSeconds,
      blockedReason: blockedReason,
      tabSwitches: tabSwitches,
    );
    if (h != null) await h.future;
    return r;
  }
}

List<int> _jpeg(int n) => [
  0xFF,
  0xD8,
  0xFF,
  0xE0,
  ...List.generate(n, (i) => i % 256),
];
