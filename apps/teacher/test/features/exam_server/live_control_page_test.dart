import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_teacher/app/app.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/data/repos/exams_repository.dart';
import 'package:mudarris_teacher/data/repos/groups_repository.dart';
import 'package:mudarris_teacher/data/sync/outbox.dart';
import 'package:mudarris_teacher/features/auth/auth_cubit.dart';
import 'package:mudarris_teacher/features/exam_server/data/exam_prep_service.dart';
import 'package:mudarris_teacher/features/exam_server/data/exam_server.dart';
import 'package:mudarris_teacher/features/exam_server/data/lan_address.dart';
import 'package:mudarris_teacher/features/exam_server/data/submission_sink.dart';
import 'package:mudarris_teacher/features/exam_server/presentation/exam_server_bloc.dart';
import 'package:mudarris_teacher/features/exam_server/presentation/live_control_page.dart';
import 'package:mudarris_teacher/features/exams/exam_control_page.dart';
import 'package:mudarris_teacher/features/exams/exam_routes.dart';
import 'package:qr_flutter/qr_flutter.dart';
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
    int Function() synced,
  })
>
pumpControl(
  WidgetTester tester, {
  PrepStatus prep = const PrepStatus(),
  String status = 'ready',
  List<String> perms = _runner,
  String role = 'assistant',
  String kind = 'online',
  int questions = 10,
}) async {
  tallScreen(tester);
  final server = FakeLanServer();
  var synced = 0;
  final exams = FakeExamsAccess(
    exams: [
      examEntry(
        fakeExamId,
        status: status,
        kind: kind,
        questionCount: questions,
      ),
    ],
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
        syncNow: () async => synced++,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (
    server: server,
    exams: exams,
    prep: fakePrep,
    cubit: cubit,
    synced: () => synced,
  );
}

Future<({FakeLanServer server, FakeExamsAccess exams, ExamServerCubit cubit})>
pumpLive(
  WidgetTester tester, {
  List<String> perms = _runner,
  String role = 'assistant',
  List<StudentSessionInfo>? sessions,
  Future<String?> Function()? localIp,
  bool started = false,
  Duration clockTick = Duration.zero,
}) async {
  tallScreen(tester);
  final server = FakeLanServer()
    ..isRunning = true
    ..examId = fakeExamId
    ..examStarted = started
    ..sessionInfos = sessions ?? [];
  final exams = FakeExamsAccess(
    exams: [examEntry(fakeExamId, status: 'running')],
  );
  final cubit = ExamServerCubit(
    server: server,
    exams: exams,
    localIp: localIp ?? () async => null,
  );
  addTearDown(cubit.close);
  await tester.pumpWidget(
    wrapApp(
      FakeAuthCubit(readyAs(role, perms)),
      LiveControlPage(cubit: cubit, examId: fakeExamId, clockTick: clockTick),
    ),
  );
  await tester.pumpAndSettle();
  return (server: server, exams: exams, cubit: cubit);
}

void main() {
  _liveStatusTests();
  group('prep card', () {
    testWidgets('not prepared: getting it is the one next step', (
      tester,
    ) async {
      final h = await pumpControl(tester, prep: _notReady);
      expect(find.byKey(const Key('prepareNow')), findsOneWidget);
      expect(find.byKey(const Key('startOnLan')), findsNothing);
      // Nothing was tried yet: no list of what is missing.
      expect(find.textContaining('لسه ما نزلش'), findsNothing);
      expect(h.server.calls, isEmpty);
    });

    testWidgets('preparing sends the exam first, then opens the way in', (
      tester,
    ) async {
      final h = await pumpControl(tester, prep: _notReady, status: 'draft');
      h.prep.onPrepare = const PrepReport(status: PrepStatus(totalImages: 5));
      await tester.tap(find.byKey(const Key('prepareNow')));
      await tester.pumpAndSettle();
      // The files are made by the server: it has to know the exam is ready.
      expect(h.exams.statuses, [(fakeExamId, ExamStatus.ready)]);
      expect(h.synced(), 1);
      expect(h.prep.prepared, [fakeExamId]);
      expect(find.byKey(const Key('startOnLan')), findsOneWidget);
      expect(find.byKey(const Key('prepareNow')), findsNothing);
    });

    testWidgets('what did not come down is named after a try', (tester) async {
      final h = await pumpControl(tester, prep: _notReady);
      h.prep.onPrepare = const PrepReport(status: _notReady);
      await tester.tap(find.byKey(const Key('prepareNow')));
      await tester.pumpAndSettle();
      expect(
        find.text('لسه ما نزلش: الأسئلة، الصور (2/5)، مفتاح دخول الطلاب'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('prepareNow')), findsOneWidget);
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

    testWidgets('ready: start opens the server and goes running', (
      tester,
    ) async {
      final h = await pumpControl(tester, prep: const PrepStatus());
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

    testWidgets('an exam without questions has no LAN card', (tester) async {
      await pumpControl(tester, status: 'draft', questions: 0);
      expect(find.byKey(const Key('startOnLan')), findsNothing);
      expect(find.byKey(const Key('prepareNow')), findsNothing);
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
      expect(find.text(kHotspotHintAr), findsOneWidget);
    });

    testWidgets('no hotspot text when the server is not running', (
      tester,
    ) async {
      final h = await pumpLive(tester);
      h.server.isRunning = false;
      h.cubit.syncFromServer();
      await tester.pumpAndSettle();
      expect(find.text(kHotspotHintAr), findsNothing);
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

    testWidgets('a second phone is asked about by name, on its own', (
      tester,
    ) async {
      final h = await pumpLive(
        tester,
        started: true,
        sessions: [session(_s1, 'أحمد علي', otherPhone: true)],
      );
      expect(find.text('عايز يكمّل من موبايل تاني'), findsOneWidget);
      // It can be somebody else with his code: never part of «approve all».
      expect(find.byKey(const Key('approveAll')), findsNothing);
      await tester.tap(find.byKey(const Key('approve:$_s1')));
      await tester.tap(find.byKey(const Key('reject:$_s1')));
      await tester.pumpAndSettle();
      expect(h.server.calls, ['newDevice:$_s1', 'refuseDevice:$_s1']);
    });

    testWidgets('the way in comes first, and folds away once it runs', (
      tester,
    ) async {
      final h = await pumpLive(
        tester,
        sessions: [session(_s1, 'أحمد علي')],
        localIp: () async => '192.168.43.1',
      );
      await tester.pumpAndSettle();
      final url = find.byKey(const Key('studentUrl'));
      expect(
        tester.getTopLeft(url).dy,
        lessThan(tester.getTopLeft(find.byKey(const Key('student:$_s1'))).dy),
      );
      h.server.examStarted = true;
      h.cubit.syncFromServer();
      await tester.pumpAndSettle();
      expect(url, findsNothing);
      // A student who comes late still needs it.
      await tester.tap(find.text('طالب لسه عايز يدخل؟'));
      await tester.pumpAndSettle();
      expect(url, findsOneWidget);
    });

    testWidgets('a student who handed in sits it again, after a question', (
      tester,
    ) async {
      final h = await pumpLive(
        tester,
        started: true,
        sessions: [session(_s1, 'أحمد علي', status: SnapshotStatus.submitted)],
      );
      await tester.tap(find.byKey(const Key('reEnter:$_s1')));
      await tester.pumpAndSettle();
      expect(h.server.calls, isEmpty);
      await tester.tap(find.byKey(const Key('confirmReEnter')));
      await tester.pumpAndSettle();
      expect(h.server.calls, ['reenter:$_s1']);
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
      expect(find.text(kHotspotHintAr), findsNothing);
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
      expect(find.text(kHotspotHintAr), findsNothing);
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
      expect(find.text(kHotspotHintAr), findsNothing);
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
      expect(find.text(kHotspotHintAr), findsOneWidget);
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
      // The page says it is over, and the results are one tap away.
      expect(find.text('الامتحان خلص'), findsOneWidget);
      expect(find.byKey(const Key('toResults')), findsOneWidget);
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

    testWidgets('the way back to a running exam is on every other page', (
      tester,
    ) async {
      final shakes = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'HapticFeedback.vibrate') {
            shakes.add(call.arguments);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final strip = find.byKey(const Key('examStrip'));
      await pump(tester, '/students');
      expect(find.text('الامتحان شغّال'), findsOneWidget);

      server.sessionInfos = [
        session(_s1, 'أحمد', pending: true),
        session(_s2, 'منى', hand: true),
      ];
      cubit.syncFromServer();
      await tester.pumpAndSettle();
      expect(find.text('طالبين مستنيينك في الامتحان'), findsOneWidget);
      expect(shakes, hasLength(1));

      await tester.tap(strip);
      await tester.pumpAndSettle();
      expect(find.byType(LiveControlPage), findsOneWidget);
      expect(strip, findsNothing);

      server.isRunning = false;
      cubit.syncFromServer();
      router.go('/students');
      await tester.pumpAndSettle();
      expect(strip, findsNothing);
      expect(shakes, hasLength(1));
    });

    testWidgets('who may not run exams is not shown the way back', (
      tester,
    ) async {
      await pump(
        tester,
        '/students',
        role: 'assistant',
        perms: const ['view_students', 'view_exams'],
      );
      expect(find.byKey(const Key('examStrip')), findsNothing);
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

  group('review fixes: cubit', () {
    late FakeLanServer server;
    late _OrderExams exams;
    late ExamServerCubit cubit;

    setUp(() {
      server = FakeLanServer();
      exams = _OrderExams(server);
      cubit = ExamServerCubit(
        server: server,
        exams: exams,
        localIp: () async => '192.168.43.1',
      );
    });
    tearDown(() => cubit.close());

    test(
      'a failed set_status enqueue on start stops the server and errors',
      () async {
        exams.saveError = StateError('db');
        await cubit.start(fakeExamId);
        expect(server.calls, ['start:$fakeExamId', 'stop']);
        expect(cubit.state.phase, LanPhase.error);
        expect(cubit.state.error, kStartFailedAr);
        expect(server.isRunning, isFalse);
      },
    );

    test('a stop() that throws in the start catch does not escape', () async {
      exams.saveError = StateError('db');
      server.stopError = StateError('socket');
      await cubit.start(fakeExamId);
      expect(cubit.state.phase, LanPhase.error);
      expect(cubit.state.error, kStartFailedAr);
    });

    test(
      'end: the server ends before set_status finished is enqueued',
      () async {
        await cubit.start(fakeExamId);
        await cubit.end();
        expect(exams.runningWhenSet, [
          (ExamStatus.running, true),
          (ExamStatus.finished, false),
        ]);
        expect(cubit.state.phase, LanPhase.idle);
      },
    );

    test(
      'end throws while the server still runs: live, controls and a retry',
      () async {
        await cubit.start(fakeExamId);
        server.endError = StateError('boom');
        await cubit.end();
        expect(cubit.state.live, isTrue);
        expect(cubit.state.examId, fakeExamId);
        expect(cubit.state.error, kEndFailedAr);
        expect(cubit.state.finishPending, isFalse);
        expect(exams.statuses, [(fakeExamId, ExamStatus.running)]);
        // A server push does not drop the message or the live state.
        server.emit([]);
        expect(cubit.state.live, isTrue);
        expect(cubit.state.error, kEndFailedAr);
        // Retry works.
        server.endError = null;
        await cubit.end();
        expect(cubit.state.phase, LanPhase.idle);
        expect(exams.statuses.last, (fakeExamId, ExamStatus.finished));
      },
    );

    test(
      'end throws after the server stopped: finish is pending, not live',
      () async {
        await cubit.start(fakeExamId);
        server
          ..endError = StateError('boom')
          ..endStopsOnError = true;
        await cubit.end();
        expect(cubit.state.finishPending, isTrue);
        expect(cubit.state.examId, fakeExamId);
        expect(cubit.state.live, isFalse);
        expect(
          exams.statuses.where((s) => s.$2 == ExamStatus.finished),
          isEmpty,
        );
      },
    );

    test('set_status finished fails after the stop: examId kept, retry only '
        're-enqueues the status', () async {
      await cubit.start(fakeExamId);
      exams.saveError = StateError('db');
      await cubit.end();
      expect(cubit.state.finishPending, isTrue);
      expect(cubit.state.examId, fakeExamId);
      expect(cubit.state.error, kFinishPendingAr);
      // A failing retry stays pending.
      await cubit.retryFinish();
      expect(cubit.state.finishPending, isTrue);
      exams.saveError = null;
      await cubit.retryFinish();
      expect(cubit.state.phase, LanPhase.idle);
      expect(cubit.state.finishPending, isFalse);
      expect(
        exams.statuses.where((s) => s.$2 == ExamStatus.finished),
        hasLength(1),
      );
      expect(server.calls.where((c) => c == 'end'), hasLength(1));
    });

    test(
      'canResume reflects a restorable snapshot, never while live',
      () async {
        expect(await cubit.canResume(fakeExamId), isFalse);
        server.restorable = true;
        expect(await cubit.canResume(fakeExamId), isTrue);
        await cubit.start(fakeExamId);
        expect(await cubit.canResume(fakeExamId), isFalse);
      },
    );

    test('block, unblock and force submit go to the server', () async {
      await cubit.start(fakeExamId);
      await cubit.block(_s1);
      await cubit.unblock(_s1);
      await cubit.unblock(_s2, newQuestions: true);
      await cubit.forceSubmit(_s1);
      expect(server.calls.skip(1), [
        'block:$_s1',
        'unblock:$_s1:false',
        'unblock:$_s2:true',
        'submit:$_s1',
      ]);
    });

    test(
      'the student URL is http://<ip>:<port> once the host is found',
      () async {
        await cubit.start(fakeExamId);
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state.studentUrl, 'http://192.168.43.1:8080');
      },
    );
  });

  group('pickStudentIp', () {
    LanAddress a(String n, String ip) => (interfaceName: n, address: ip);

    test('prefers the hotspot range, then private ranges, never public or '
        'link-local', () {
      expect(
        pickStudentIp([
          a('rmnet0', '100.72.1.4'),
          a('wlan0', '10.0.0.7'),
          a('ap0', '192.168.43.1'),
        ]),
        '192.168.43.1',
      );
      expect(
        pickStudentIp([a('w', '10.0.0.7'), a('x', '192.168.1.20')]),
        '192.168.1.20',
      );
      expect(pickStudentIp([a('w', '172.20.1.2')]), '172.20.1.2');
      expect(
        pickStudentIp([
          a('w', '172.32.1.2'),
          a('x', '169.254.1.1'),
          a('y', '8.8.8.8'),
        ]),
        isNull,
      );
      expect(pickStudentIp(const []), isNull);
    });
  });

  group('review fixes: live page', () {
    testWidgets('shows the full student URL, large, next to the hotspot text', (
      tester,
    ) async {
      await pumpLive(tester, localIp: () async => '192.168.43.1');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('studentUrl')), findsOneWidget);
      expect(find.text('http://192.168.43.1:8080'), findsOneWidget);
      expect(find.byKey(const Key('noStudentUrl')), findsNothing);
      expect(find.byKey(const Key('studentQr')), findsOneWidget);
      expect(find.byType(QrImageView), findsOneWidget);
    });

    testWidgets('without an address it says so instead of a bare port', (
      tester,
    ) async {
      await pumpLive(tester);
      expect(find.byKey(const Key('noStudentUrl')), findsOneWidget);
      expect(find.byKey(const Key('studentUrl')), findsNothing);
      expect(find.byKey(const Key('studentQr')), findsNothing);
    });

    testWidgets('end failing keeps the controls and shows the Arabic error', (
      tester,
    ) async {
      final h = await pumpLive(tester);
      h.server.endError = StateError('boom');
      await tester.tap(find.byKey(const Key('endExam')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmEnd')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('liveError')), findsOneWidget);
      expect(find.text(kEndFailedAr), findsOneWidget);
      expect(find.byKey(const Key('endExam')), findsOneWidget);
      // Retry from the same button.
      h.server.endError = null;
      await tester.tap(find.byKey(const Key('endExam')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmEnd')));
      await tester.pumpAndSettle();
      expect(h.exams.statuses.last.$2, ExamStatus.finished);
    });

    testWidgets('a pending finish shows an accurate message and a retry that '
        'only re-enqueues the status', (tester) async {
      final h = await pumpLive(tester);
      h.exams.saveError = StateError('db');
      await tester.tap(find.byKey(const Key('endExam')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmEnd')));
      await tester.pumpAndSettle();
      expect(find.text(kFinishPendingAr), findsOneWidget);
      expect(find.byKey(const Key('retryFinish')), findsOneWidget);
      h.exams.saveError = null;
      await tester.tap(find.byKey(const Key('retryFinish')));
      await tester.pumpAndSettle();
      expect(h.exams.statuses, [(fakeExamId, ExamStatus.finished)]);
      expect(h.server.calls.where((c) => c == 'end'), hasLength(1));
      expect(find.byKey(const Key('retryFinish')), findsNothing);
    });

    testWidgets('the clock counts down between server pushes and the timer '
        'dies with the page', (tester) async {
      await pumpLive(
        tester,
        started: true,
        clockTick: const Duration(seconds: 1),
      );
      expect(find.text('45:00'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('44:57'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      // Nothing left pending: would throw on a leaked periodic timer.
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('a paused exam does not tick', (tester) async {
      final h = await pumpLive(
        tester,
        started: true,
        clockTick: const Duration(seconds: 1),
      );
      h.cubit.pause();
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('45:00'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('block asks first, then blocks', (tester) async {
      final h = await pumpLive(tester, sessions: [session(_s1, 'منى')]);
      await tester.tap(find.byKey(const Key('block:$_s1')));
      await tester.pumpAndSettle();
      expect(h.server.calls, isEmpty);
      await tester.tap(find.byKey(const Key('confirmBlock')));
      await tester.pumpAndSettle();
      expect(h.server.calls, ['block:$_s1']);
    });

    testWidgets('force submit asks first, then submits', (tester) async {
      final h = await pumpLive(tester, sessions: [session(_s1, 'منى')]);
      await tester.tap(find.byKey(const Key('forceSubmit:$_s1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmForceSubmit')));
      await tester.pumpAndSettle();
      expect(h.server.calls, ['submit:$_s1']);
    });

    testWidgets('unblock offers the same questions or new ones', (
      tester,
    ) async {
      final h = await pumpLive(
        tester,
        sessions: [session(_s1, 'منى', status: SnapshotStatus.blocked)],
      );
      expect(find.byKey(const Key('block:$_s1')), findsNothing);
      await tester.tap(find.byKey(const Key('unblock:$_s1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('unblockNew')));
      await tester.pumpAndSettle();
      expect(h.server.calls, ['unblock:$_s1:true']);
      await tester.tap(find.byKey(const Key('unblock:$_s1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('unblockSame')));
      await tester.pumpAndSettle();
      expect(h.server.calls.last, 'unblock:$_s1:false');
    });

    testWidgets('cancelling a block dialog does nothing', (tester) async {
      final h = await pumpLive(tester, sessions: [session(_s1, 'منى')]);
      await tester.tap(find.byKey(const Key('block:$_s1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('إلغاء'));
      await tester.pumpAndSettle();
      expect(h.server.calls, isEmpty);
    });

    testWidgets('the prep card offers to resume after a kill with a snapshot', (
      tester,
    ) async {
      tallScreen(tester);
      final server = FakeLanServer()..restorable = true;
      final exams = FakeExamsAccess(
        exams: [examEntry(fakeExamId, status: 'running')],
      );
      final cubit = ExamServerCubit(
        server: server,
        exams: exams,
        localIp: () async => null,
      );
      addTearDown(cubit.close);
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs('assistant', _runner)),
          ExamControlPage(
            exams: exams,
            examId: fakeExamId,
            prep: FakePrep(const PrepStatus()),
            lan: cubit,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('resumePrompt')), findsOneWidget);
      final button = tester.widget<MdButton>(
        find.byKey(const Key('startOnLan')),
      );
      expect(button.label, 'كمّل الامتحان');
    });

    testWidgets('no resume prompt without a snapshot', (tester) async {
      await pumpControl(tester, status: 'ready');
      expect(find.byKey(const Key('resumePrompt')), findsNothing);
    });
  });

  test('examsNestedPermission maps the live page to run_exams', () {
    expect(examsNestedPermission(examLiveRoute(fakeExamId)), 'run_exams');
  });
}

/// Records whether the server was still running at each `setStatus`.
class _OrderExams extends FakeExamsAccess {
  _OrderExams(this.server);

  final FakeLanServer server;
  final runningWhenSet = <(ExamStatus, bool)>[];

  @override
  Future<void> setStatus(String examId, ExamStatus status) async {
    await super.setStatus(examId, status);
    runningWhenSet.add((status, server.isRunning));
  }
}

void _liveStatusTests() {
  group('B-I1: generic status buttons while the LAN server is live', () {
    Future<void> pumpControlLive(
      WidgetTester tester, {
      required bool liveForThisExam,
    }) async {
      tallScreen(tester);
      final server = FakeLanServer()
        ..isRunning = true
        ..examId = liveForThisExam ? fakeExamId : 'other-exam'
        ..examStarted = true;
      final exams = FakeExamsAccess(
        exams: [examEntry(fakeExamId, status: 'running')],
      );
      final cubit = ExamServerCubit(server: server, exams: exams);
      addTearDown(cubit.close);
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs('assistant', _runner)),
          ExamControlPage(
            exams: exams,
            examId: fakeExamId,
            prep: FakePrep(const PrepStatus()),
            lan: cubit,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      'live for this exam: finish is disabled with a hint, and pause is gone',
      (tester) async {
        await pumpControlLive(tester, liveForThisExam: true);
        final b = tester.widget<MdButton>(
          find.byKey(const Key('status:finished')),
        );
        expect(b.onPressed, isNull);
        // The live page pauses it: here the server's clock would go on.
        expect(find.byKey(const Key('status:paused')), findsNothing);
        expect(find.byKey(const Key('liveStatusHint')), findsOneWidget);
        expect(find.byKey(const Key('openLive')), findsOneWidget);
      },
    );

    testWidgets('not live for this exam: the buttons work as before', (
      tester,
    ) async {
      await pumpControlLive(tester, liveForThisExam: false);
      final b = tester.widget<MdButton>(
        find.byKey(const Key('status:finished')),
      );
      expect(b.onPressed, isNotNull);
      expect(find.byKey(const Key('liveStatusHint')), findsNothing);
    });
  });
}
