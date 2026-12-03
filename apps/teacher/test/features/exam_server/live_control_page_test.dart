import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/app/app.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/data/repos/exams_repository.dart';
import 'package:mudarris_teacher/data/repos/groups_repository.dart';
import 'package:mudarris_teacher/data/sync/outbox.dart';
import 'package:mudarris_teacher/features/auth/auth_cubit.dart';
import 'package:mudarris_teacher/features/exam_server/data/exam_prep_service.dart';
import 'package:mudarris_teacher/features/exam_server/data/exam_server.dart';
import 'package:mudarris_teacher/features/exam_server/presentation/exam_server_bloc.dart';
import 'package:mudarris_teacher/features/exam_server/presentation/live_control_page.dart';
import 'package:mudarris_teacher/features/exams/exam_control_page.dart';
import 'package:mudarris_teacher/features/exams/exam_routes.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_exams.dart';
import '../../support/fake_groups.dart';
import '../../support/fake_lan.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_question_bank.dart';
import '../../support/fake_staff.dart';
import '../../support/fake_students.dart';
import '../../support/fake_sync.dart';
import '../../support/ffi_db_opener.dart';
import '../../support/pump_app.dart';

const _s1 = '00000000-0000-4000-8000-000000000a01';
const _s2 = '00000000-0000-4000-8000-000000000a02';
const _runner = ['view_exams', 'run_exams'];
const _hotspot =
    'شغّل نقطة الاتصال (Hotspot) على هذا الهاتف واطلب من الطلاب الاتصال بها.';

const _notReady = PrepStatus(
  missingQuestions: true,
  missingSecret: true,
  missingImages: 3,
  totalImages: 5,
);

Future<
  ({
    FakeLanServer server,
    FakeExamsAccess exams,
    FakePrep prep,
    ExamServerCubit cubit,
  })
>
pumpControl(
  WidgetTester tester, {
  PrepStatus prep = const PrepStatus(),
  String status = 'ready',
  List<String> perms = _runner,
  String role = 'assistant',
  String kind = 'online',
}) async {
  tallScreen(tester);
  final server = FakeLanServer();
  final exams = FakeExamsAccess(
    exams: [examEntry(fakeExamId, status: status, kind: kind)],
  );
  final cubit = ExamServerCubit(server: server, exams: exams);
  addTearDown(cubit.close);
  final fakePrep = FakePrep(prep);
  await tester.pumpWidget(
    wrapApp(
      FakeAuthCubit(readyAs(role, perms)),
      ExamControlPage(
        exams: exams,
        examId: fakeExamId,
        groups: FakeGroupsAccess([
          GroupEntry(GroupRow.fromJson(groupJson(fakeGroupId)), pending: false),
        ]),
        prep: fakePrep,
        lan: cubit,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (server: server, exams: exams, prep: fakePrep, cubit: cubit);
}

Future<({FakeLanServer server, FakeExamsAccess exams, ExamServerCubit cubit})>
pumpLive(
  WidgetTester tester, {
  List<String> perms = _runner,
  String role = 'assistant',
  List<StudentSessionInfo>? sessions,
}) async {
  tallScreen(tester);
  final server = FakeLanServer()
    ..isRunning = true
    ..examId = fakeExamId
    ..sessionInfos = sessions ?? [];
  final exams = FakeExamsAccess(
    exams: [examEntry(fakeExamId, status: 'running')],
  );
  final cubit = ExamServerCubit(server: server, exams: exams);
  addTearDown(cubit.close);
  await tester.pumpWidget(
    wrapApp(
      FakeAuthCubit(readyAs(role, perms)),
      LiveControlPage(cubit: cubit, examId: fakeExamId),
    ),
  );
  await tester.pumpAndSettle();
  return (server: server, exams: exams, cubit: cubit);
}

void main() {
  group('prep card', () {
    testWidgets('not prepared: start is disabled and its tooltip names what is '
        'missing', (tester) async {
      final h = await pumpControl(tester, prep: _notReady);
      expect(find.text('الأسئلة'), findsOneWidget);
      expect(find.text('الصور (2/5)'), findsOneWidget);
      expect(find.text('مفتاح الشبكة المحلية'), findsOneWidget);
      expect(find.text('جهّز الآن'), findsOneWidget);
      final tip = tester.widget<Tooltip>(
        find.ancestor(
          of: find.byKey(const Key('startOnLan')),
          matching: find.byType(Tooltip),
        ),
      );
      expect(tip.message, contains('الأسئلة'));
      expect(tip.message, contains('الصور (2/5)'));
      expect(tip.message, contains('مفتاح الشبكة المحلية'));
      await tester.tap(find.byKey(const Key('startOnLan')));
      await tester.pumpAndSettle();
      expect(h.server.calls, isEmpty);
      expect(h.exams.statuses, isEmpty);
    });

    testWidgets('prepare now calls the prep service and refreshes the '
        'checklist', (tester) async {
      final h = await pumpControl(tester, prep: _notReady);
      h.prep.onPrepare = const PrepReport(status: PrepStatus(totalImages: 5));
      await tester.tap(find.byKey(const Key('prepareNow')));
      await tester.pumpAndSettle();
      expect(h.prep.prepared, [fakeExamId]);
      expect(find.text('الصور (5/5)'), findsOneWidget);
      final tip = find.ancestor(
        of: find.byKey(const Key('startOnLan')),
        matching: find.byType(Tooltip),
      );
      expect(tip, findsNothing);
    });

    testWidgets('prepare errors are shown in Egyptian Arabic, never raw', (
      tester,
    ) async {
      final h = await pumpControl(tester, prep: _notReady);
      h.prep.onPrepare = PrepReport(
        status: _notReady,
        errors: [NetworkException('SocketException: Failed host lookup')],
      );
      await tester.tap(find.byKey(const Key('prepareNow')));
      await tester.pumpAndSettle();
      expect(find.text('محتاج اتصال بالإنترنت.'), findsOneWidget);
      expect(find.textContaining('SocketException'), findsNothing);
    });

    testWidgets('a stale hash is reported as the exam being edited', (
      tester,
    ) async {
      await pumpControl(
        tester,
        prep: const PrepStatus(missingQuestions: true, staleHash: true),
      );
      expect(find.byKey(const Key('prepStale')), findsOneWidget);
    });

    testWidgets('ready: start enables, starts the server and goes running', (
      tester,
    ) async {
      final h = await pumpControl(tester, prep: const PrepStatus());
      expect(
        find.ancestor(
          of: find.byKey(const Key('startOnLan')),
          matching: find.byType(Tooltip),
        ),
        findsNothing,
      );
      await tester.tap(find.byKey(const Key('startOnLan')));
      await tester.pumpAndSettle();
      expect(h.server.calls, ['start:$fakeExamId']);
      expect(h.exams.statuses, [(fakeExamId, ExamStatus.running)]);
    });

    testWidgets('a server start error is shown in Arabic and nothing is '
        'enqueued', (tester) async {
      final h = await pumpControl(tester, prep: const PrepStatus());
      h.server.startError = const ExamServerStartError(
        ExamStartProblem.noPort,
        'مفيش بورت فاضي للسيرفر. اقفل أي تطبيق تاني وجرّب.',
      );
      await tester.tap(find.byKey(const Key('startOnLan')));
      await tester.pumpAndSettle();
      expect(
        find.text('مفيش بورت فاضي للسيرفر. اقفل أي تطبيق تاني وجرّب.'),
        findsOneWidget,
      );
      expect(h.exams.statuses, isEmpty);
    });

    testWidgets('another exam live: a dialog says so and nothing starts', (
      tester,
    ) async {
      final h = await pumpControl(tester, prep: const PrepStatus());
      h.server
        ..isRunning = true
        ..examId = fakeExamId2;
      h.cubit.syncFromServer();
      await tester.tap(find.byKey(const Key('startOnLan')));
      await tester.pumpAndSettle();
      expect(find.text('امتحان تاني شغّال'), findsOneWidget);
      await tester.tap(find.byKey(const Key('otherLiveOk')));
      await tester.pumpAndSettle();
      expect(find.text('امتحان تاني شغّال'), findsNothing);
      expect(h.server.calls, isEmpty);
    });

    testWidgets('a paper exam has no LAN card', (tester) async {
      await pumpControl(tester, kind: 'paper', prep: _notReady);
      expect(find.byKey(const Key('startOnLan')), findsNothing);
    });

    testWidgets('a draft exam has no LAN card', (tester) async {
      await pumpControl(tester, status: 'draft', prep: _notReady);
      expect(find.byKey(const Key('startOnLan')), findsNothing);
    });

    testWidgets('without run_exams the card, start and live entry are gone', (
      tester,
    ) async {
      await pumpControl(
        tester,
        prep: const PrepStatus(),
        perms: const ['view_exams', 'create_exams'],
      );
      expect(find.byKey(const Key('startOnLan')), findsNothing);
      expect(find.byKey(const Key('prepareNow')), findsNothing);
      expect(find.byKey(const Key('openLive')), findsNothing);
    });

    testWidgets('while the server runs the page offers the live control', (
      tester,
    ) async {
      final h = await pumpControl(
        tester,
        status: 'running',
        prep: const PrepStatus(),
      );
      h.server
        ..isRunning = true
        ..examId = fakeExamId;
      h.cubit.syncFromServer();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('openLive')), findsOneWidget);
      expect(find.byKey(const Key('startOnLan')), findsNothing);
    });
  });

  group('live control page', () {
    testWidgets('the hotspot instructions appear while the server runs', (
      tester,
    ) async {
      await pumpLive(tester);
      expect(find.text(_hotspot), findsOneWidget);
      expect(find.textContaining('8080'), findsOneWidget);
    });

    testWidgets('no hotspot text when the server is not running', (
      tester,
    ) async {
      final h = await pumpLive(tester);
      h.server.isRunning = false;
      h.cubit.syncFromServer();
      await tester.pumpAndSettle();
      expect(find.text(_hotspot), findsNothing);
    });

    testWidgets('shows students with presence and raised hands', (
      tester,
    ) async {
      await pumpLive(
        tester,
        sessions: [
          session(_s1, 'أحمد علي', hand: true),
          session(_s2, 'منى سعيد', away: true),
        ],
      );
      expect(find.text('أحمد علي'), findsOneWidget);
      expect(find.text('منى سعيد'), findsOneWidget);
      expect(find.byKey(const Key('hand:$_s1')), findsOneWidget);
      expect(find.textContaining('عندي سؤال'), findsOneWidget);
      expect(find.byKey(const Key('away:$_s2')), findsOneWidget);
      expect(find.byKey(const Key('away:$_s1')), findsNothing);
    });

    testWidgets('answering a raised hand calls the server', (tester) async {
      final h = await pumpLive(
        tester,
        sessions: [session(_s1, 'أحمد علي', hand: true)],
      );
      await tester.tap(find.byKey(const Key('hand:$_s1')));
      await tester.pumpAndSettle();
      expect(h.server.calls, ['hand:$_s1']);
    });

    testWidgets('an approve-queue entry approves through the server', (
      tester,
    ) async {
      final h = await pumpLive(
        tester,
        sessions: [
          session(_s1, 'أحمد علي', pending: true),
          session(_s2, 'منى سعيد'),
        ],
      );
      expect(find.byKey(const Key('approve:$_s1')), findsOneWidget);
      expect(find.byKey(const Key('approve:$_s2')), findsNothing);
      await tester.tap(find.byKey(const Key('approve:$_s1')));
      await tester.pumpAndSettle();
      expect(h.server.calls, ['approve:$_s1']);
      // The server's next push removes the entry from the queue.
      expect(find.byKey(const Key('approve:$_s1')), findsNothing);
    });

    testWidgets('reject and approve-all call the server', (tester) async {
      final h = await pumpLive(
        tester,
        sessions: [session(_s1, 'أحمد علي', pending: true)],
      );
      await tester.tap(find.byKey(const Key('reject:$_s1')));
      await tester.tap(find.byKey(const Key('approveAll')));
      await tester.pumpAndSettle();
      expect(h.server.calls, ['reject:$_s1', 'approveAll']);
    });

    testWidgets('begin releases the exam to the students', (tester) async {
      final h = await pumpLive(tester);
      await tester.tap(find.byKey(const Key('beginExam')));
      await tester.pumpAndSettle();
      expect(h.server.calls, ['begin']);
      expect(find.byKey(const Key('beginExam')), findsNothing);
    });

    testWidgets('pause, resume and extend call the server', (tester) async {
      final h = await pumpLive(tester);
      h.server.examStarted = true;
      h.cubit.syncFromServer();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('pause')));
      await tester.pumpAndSettle();
      expect(h.server.calls, ['pause']);
      expect(find.byKey(const Key('pause')), findsNothing);
      await tester.tap(find.byKey(const Key('resume')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('extend:5')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('extend:10')));
      await tester.pumpAndSettle();
      expect(h.server.calls, ['pause', 'resume', 'extend:5', 'extend:10']);
    });

    testWidgets('broadcast sends the trimmed text and clears the field', (
      tester,
    ) async {
      final h = await pumpLive(tester);
      await tester.enterText(
        find.byKey(const Key('broadcastText')),
        '  ركّزوا  ',
      );
      await tester.tap(find.byKey(const Key('sendBroadcast')));
      await tester.pumpAndSettle();
      expect(h.server.calls, ['message:ركّزوا']);
      expect(find.text('ركّزوا'), findsNothing);
    });

    testWidgets('an empty broadcast sends nothing', (tester) async {
      final h = await pumpLive(tester);
      await tester.tap(find.byKey(const Key('sendBroadcast')));
      await tester.pumpAndSettle();
      expect(h.server.calls, isEmpty);
    });

    testWidgets('ending asks first, then ends and moves the exam to finished', (
      tester,
    ) async {
      final h = await pumpLive(tester);
      await tester.tap(find.byKey(const Key('endExam')));
      await tester.pumpAndSettle();
      expect(h.server.calls, isEmpty);
      await tester.tap(find.byKey(const Key('confirmEnd')));
      await tester.pumpAndSettle();
      expect(h.server.calls, ['end']);
      expect(h.exams.statuses, [(fakeExamId, ExamStatus.finished)]);
      expect(find.text(_hotspot), findsNothing);
    });

    testWidgets('cancelling the end dialog ends nothing', (tester) async {
      final h = await pumpLive(tester);
      await tester.tap(find.byKey(const Key('endExam')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('إلغاء'));
      await tester.pumpAndSettle();
      expect(h.server.calls, isEmpty);
      expect(h.exams.statuses, isEmpty);
    });

    testWidgets('without run_exams nothing of the control is shown', (
      tester,
    ) async {
      await pumpLive(
        tester,
        perms: const ['view_exams'],
        sessions: [session(_s1, 'أحمد علي', pending: true)],
      );
      expect(find.text(_hotspot), findsNothing);
      expect(find.byKey(const Key('approve:$_s1')), findsNothing);
      expect(find.byKey(const Key('endExam')), findsNothing);
      expect(find.byKey(const Key('pause')), findsNothing);
    });

    testWidgets('a signed-out state shows nothing (fails closed)', (
      tester,
    ) async {
      tallScreen(tester);
      final server = FakeLanServer()..isRunning = true;
      final cubit = ExamServerCubit(server: server, exams: FakeExamsAccess());
      addTearDown(cubit.close);
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(const AuthSignedOut()),
          LiveControlPage(cubit: cubit, examId: fakeExamId),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(_hotspot), findsNothing);
    });

    testWidgets('a server error is shown in Arabic', (tester) async {
      final h = await pumpLive(tester);
      h.server.onError?.call('Saving the room failed: boom');
      await tester.pumpAndSettle();
      expect(find.textContaining('boom'), findsNothing);
      expect(find.byKey(const Key('serverProblem')), findsOneWidget);
    });
  });

  group('exam.set_status through the real repository', () {
    late Database db;
    late Outbox outbox;
    late ExamsRepository repo;
    late FakeLanServer server;
    late ExamServerCubit cubit;

    setUp(() async {
      db = await FfiDbOpener().open('live');
      outbox = Outbox(db);
      repo = ExamsRepository(db: db, outbox: outbox);
      final spec = feedTableFor('exams')!;
      final data = examJson(fakeExamId, status: 'ready');
      await db.insert(spec.table, spec.toRow(fakeExamId, data));
      server = FakeLanServer();
      cubit = ExamServerCubit(server: server, exams: repo);
    });
    tearDown(() async {
      await cubit.close();
      await db.close();
    });

    Future<List<Map<String, dynamic>>> payloads() async => [
      for (final e in await outbox.pending())
        if (e.type == 'exam.set_status') e.payloadMap,
    ];

    // setStatusSchema in apps/api/src/exams/exam.commands.ts: strict
    // { examId: uuid, status: enum }.
    void expectValid(Map<String, dynamic> p, String status) {
      expect(p.keys.toSet(), {'examId', 'status'});
      expect(
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
        ).hasMatch(p['examId'] as String),
        isTrue,
      );
      expect(p['examId'], fakeExamId);
      expect(p['status'], status);
    }

    test('starting on the LAN enqueues set_status running', () async {
      await cubit.start(fakeExamId);
      final all = await payloads();
      expect(all, hasLength(1));
      expectValid(all.single, 'running');
      expect(
        (await repo.watchOne(fakeExamId).first)!.exam.status,
        ExamStatus.running,
      );
      expect(server.calls, ['start:$fakeExamId']);
    });

    test(
      'ending enqueues set_status finished after the server ended',
      () async {
        await cubit.start(fakeExamId);
        await cubit.end();
        final all = await payloads();
        expect(all, hasLength(2));
        expectValid(all.first, 'running');
        expectValid(all.last, 'finished');
        expect(server.calls, ['start:$fakeExamId', 'end']);
        expect(cubit.state.phase, LanPhase.idle);
      },
    );

    test('restarting a paused exam enqueues running; an already running one '
        'enqueues nothing', () async {
      await repo.setStatus(fakeExamId, ExamStatus.running);
      await cubit.start(fakeExamId);
      expect(await payloads(), hasLength(1));
      await cubit.end();
      await repo.setStatus(fakeExamId, ExamStatus.running);
      await repo.setStatus(fakeExamId, ExamStatus.paused);
      await cubit.start(fakeExamId);
      final all = await payloads();
      expectValid(all.last, 'running');
    });

    test('a failed server start enqueues nothing', () async {
      server.startError = const ExamServerStartError(
        ExamStartProblem.filesMissing,
        'x',
      );
      await cubit.start(fakeExamId);
      expect(await payloads(), isEmpty);
      expect(cubit.state.phase, LanPhase.error);
      expect(cubit.state.error, 'x');
    });
  });

  group('under the real router shell', () {
    late GoRouter router;
    late FakeExamsAccess exams;
    late FakeLanServer server;
    late ExamServerCubit cubit;

    Future<void> pump(
      WidgetTester tester,
      String location, {
      String status = 'running',
      String role = 'owner',
      List<String> perms = const [],
    }) async {
      tallScreen(tester);
      final auth = FakeAuthCubit(readyAs(role, perms));
      router = buildRouter(auth: auth);
      exams = FakeExamsAccess(exams: [examEntry(fakeExamId, status: status)]);
      server = FakeLanServer()
        ..isRunning = true
        ..examId = fakeExamId;
      cubit = ExamServerCubit(server: server, exams: exams);
      addTearDown(cubit.close);
      final sync = FakeSyncAccess()
        ..exams = exams
        ..examControl = cubit
        ..examPrep = FakePrep(const PrepStatus())
        ..groups = FakeGroupsAccess([
          GroupEntry(GroupRow.fromJson(groupJson(fakeGroupId)), pending: false),
        ])
        ..students = FakeStudentsAccess()
        ..questionBank = FakeQuestionBankAccess()
        ..profile = FakeProfileAccess(profileJson());
      await tester.pumpWidget(
        TeacherApp(
          router: router,
          auth: auth,
          sync: sync,
          staff: FakeStaffAccess(),
        ),
      );
      await tester.pumpAndSettle();
      router.go(location);
      await tester.pumpAndSettle();
    }

    testWidgets('the live route opens with run_exams and the end dialog works '
        'under the shell', (tester) async {
      await pump(tester, examLiveRoute(fakeExamId));
      expect(find.byType(LiveControlPage), findsOneWidget);
      expect(find.text(_hotspot), findsOneWidget);
      await tester.tap(find.byKey(const Key('endExam')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('confirmEnd')), findsOneWidget);
      await tester.tap(find.byKey(const Key('confirmEnd')));
      await tester.pumpAndSettle();
      // The dialog closed through its own context; the shell page is still there.
      expect(find.byKey(const Key('confirmEnd')), findsNothing);
      expect(find.byType(LiveControlPage), findsOneWidget);
      expect(server.calls, ['end']);
      expect(exams.statuses, [(fakeExamId, ExamStatus.finished)]);
    });

    testWidgets('the live route needs run_exams: a viewer goes to the exams '
        'section', (tester) async {
      await pump(
        tester,
        examLiveRoute(fakeExamId),
        role: 'assistant',
        perms: const ['view_exams'],
      );
      expect(find.byType(LiveControlPage), findsNothing);
      expect(find.byType(ExamControlPage), findsNothing);
    });

    testWidgets('the control page opens the live page from its button', (
      tester,
    ) async {
      await pump(tester, examRoute(fakeExamId));
      await tester.tap(find.byKey(const Key('openLive')));
      await tester.pumpAndSettle();
      expect(find.byType(LiveControlPage), findsOneWidget);
    });
  });

  test('examsNestedPermission maps the live page to run_exams', () {
    expect(examsNestedPermission(examLiveRoute(fakeExamId)), 'run_exams');
  });
}
