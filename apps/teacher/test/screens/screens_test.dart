// Every main screen of the teacher app on a small phone with the real fonts, through the real router and shell over
// fakes. Fails when a screen throws or overflows. With SCREENS_DIR set it also writes one PNG per screen (the
// `screens` workflow uploads them).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_kit/mudarris_kit.dart';
import 'package:mudarris_teacher/app/app.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/data/repos/exam_results_repository.dart';
import 'package:mudarris_teacher/data/repos/follow_up_repository.dart';
import 'package:mudarris_teacher/data/repos/groups_repository.dart';
import 'package:mudarris_teacher/data/repos/students_repository.dart';
import 'package:mudarris_teacher/features/auth/auth_cubit.dart';
import 'package:mudarris_teacher/features/exam_server/presentation/exam_server_bloc.dart';
import 'package:mudarris_teacher/features/subscription/subscription_page.dart';
import 'package:mudarris_teacher/features/sync/sync_controls.dart';

import '../support/activity_log.dart';
import '../support/fake_account.dart';
import '../support/fake_alerts.dart';
import '../support/fake_attendance.dart';
import '../support/fake_auth_cubit.dart';
import '../support/fake_billing.dart';
import '../support/fake_cash.dart';
import '../support/fake_classes.dart';
import '../support/fake_exam_results.dart';
import '../support/fake_exams.dart';
import '../support/fake_expenses.dart';
import '../support/fake_follow_up.dart';
import '../support/fake_groups.dart';
import '../support/fake_homework.dart';
import '../support/fake_lan.dart';
import '../support/fake_money.dart';
import '../support/fake_profile.dart';
import '../support/fake_question_bank.dart';
import '../support/fake_registrations.dart';
import '../support/fake_results.dart';
import '../support/fake_staff.dart';
import '../support/fake_students.dart';
import '../support/fake_sync.dart';
import '../support/fake_templates.dart';
import '../support/pump_app.dart';
import '../support/screen_shot.dart';

String _id(int n) =>
    '00000000-0000-4000-8000-${n.toString().padLeft(12, '0')}';

const _names = [
  'أحمد علي محمود',
  'منى سعيد إبراهيم',
  'يوسف خالد عبد الرحمن',
  'سلمى حسن',
  'عمر طارق عبد العزيز السيد',
  'مريم أشرف',
  'زياد محمد فتحي',
  'نور الدين هشام',
];

StudentRow _student(int i) => StudentRow.fromJson(
  studentJson(
    _id(100 + i),
    name: _names[i],
    groupId: _id(1 + i % 2),
    parentPhone: '01012345678',
  ),
);

final _groups = [
  GroupEntry(
    GroupRow.fromJson(
      groupJson(_id(1), name: 'تالتة ثانوي، السبت', maxStudents: 30),
    ),
    pending: false,
  ),
  GroupEntry(
    GroupRow.fromJson(
      groupJson(_id(2), name: 'تانية ثانوي، سنتر النور', color: '#2A4B8D'),
    ),
    pending: false,
  ),
];

FakeSyncAccess _sync() => FakeSyncAccess()
  ..profile = FakeProfileAccess(profileJson(name: 'أحمد حسن', payWallet: '01012345678', payInstapay: 'ahmed.hassan@instapay'))
  ..groups = FakeGroupsAccess(_groups)
  ..students = FakeStudentsAccess([
    for (var i = 0; i < _names.length; i++)
      StudentEntry(
        _student(i),
        pending: i == 3,
      ),
  ])
  ..attendance = FakeAttendanceAccess(
    initial: [
      attendanceEntry(
        _id(100),
        _id(1),
        '2026-12-04',
        AttendanceStatus.present,
      ),
      attendanceEntry(_id(102), _id(1), '2026-12-04', AttendanceStatus.absent),
    ],
  )
  ..homework = FakeHomeworkAccess()
  ..classes = FakeClassesAccess(
    initial: [
      classDay(
        _id(1),
        '2026-11-28',
        topic: 'الحركة الدائرية المنتظمة',
        homework: 'صفحة 40 من 1 لـ10\nوحل امتحان الباب الأول من كتاب الوزارة',
      ),
      classDay(_id(1), '2026-11-21', topic: 'قوانين نيوتن', homework: 'ص 33'),
      classDay(_id(1), '2026-10-31', topic: 'الشغل والطاقة'),
      classDay(
        _id(1),
        '2026-12-05',
        plan: ClassPlan.moved,
        newDate: '2026-12-06',
        newTime: '18:30',
        note: 'القاعة مش فاضية يوم السبت',
      ),
      classDay(_id(1), '2026-12-12', plan: ClassPlan.cancelled),
      classDay(
        _id(1),
        '2026-12-11',
        plan: ClassPlan.extra,
        newTime: '14:00',
        minutes: 120,
      ),
    ],
  )
  ..money = (FakeMoneyAccess(
    initial: [
      invoiceView(_id(100), '2026-12', collected: '300.00', status: 'paid'),
      invoiceView(
        _id(101),
        '2026-12',
        net: '360.00',
        collected: '120.00',
        status: 'partial',
        overdue: true,
        extras: [
          extra(_id(901), 'ملزمة الباب التاني', '60.00'),
          extra(_id(902), 'كتاب', '100.00', pending: true),
        ],
      ),
      invoiceView(_id(102), '2026-12'),
      invoiceView(_id(104), '2026-12', overdue: true),
    ],
  )
    ..conflicts = [conflictRow(_id(101))]
    ..report = MoneyReport.fromJson(const {
      'month': '2026-12',
      'expected': '57500.00',
      'collected': '47500.00',
      'outstanding': '10000.00',
      'overdueOutstanding': '2400.00',
      'creditTotal': '350.00',
      'counts': {
        'invoices': 142,
        'paid': 110,
        'partial': 13,
        'pending': 11,
        'overdue': 8,
        'cancelled': 2,
      },
    }))
  ..cash = FakeCashAccess(
    kept: const {'u2': 'سارة محمد'},
    initial: [
      cashEntry(_id(100), '2026-12-04', '300.00', time: '18:42', pending: true),
      cashEntry(
        _id(101),
        '2026-12-04',
        '120.00',
        time: '17:55',
        method: PaymentMethod.instapay,
      ),
      cashEntry(_id(102), '2026-12-04', '250.00', time: '17:31', by: 'u2'),
      cashEntry(
        _id(103),
        '2026-12-04',
        '300.00',
        time: '17:30',
        by: 'u2',
        month: '2026-11',
      ),
      cashEntry(_id(104), '2026-12-04', '50.00', time: '17:10', back: true),
      for (var i = 0; i < 9; i++)
        cashEntry(
          _id(100 + i % 6),
          '2026-12-0${1 + i % 3}',
          '300.00',
          by: i.isEven ? 'u1' : 'u2',
          method: i % 4 == 1 ? PaymentMethod.wallet : PaymentMethod.cash,
        ),
    ],
  )
  ..expenses = FakeExpensesAccess(
    initial: [
      expenseEntry(
        _id(800),
        '2026-12-04',
        ExpenseCategory.printing,
        '85.00',
        note: 'تصوير ملزمة الباب التاني',
      ),
      expenseEntry(
        _id(801),
        '2026-12-01',
        ExpenseCategory.rent,
        '1200.00',
        note: 'قاعة سنتر النور',
      ),
      expenseEntry(
        _id(802),
        '2026-11-01',
        ExpenseCategory.rent,
        '1200.00',
        note: 'قاعة سنتر النور',
      ),
      expenseEntry(
        _id(803),
        '2026-11-28',
        ExpenseCategory.staff,
        '900.00',
        note: 'سارة',
      ),
    ],
  )
  ..registrations = FakeRegistrationsAccess([
    registrationRow(
      _id(300),
      name: 'منى سعيد إبراهيم حسن',
      groupId: _id(1),
      submittedAt: '2026-12-04T15:20:00.000Z',
    ),
    registrationRow(_id(301), name: 'كريم مصطفى عبد الحميد', phone: null),
  ])
  ..billingSummary = FakeBillingSummaryAccess(
    summaryOf(
      status: 'trial',
      plan: 'pro',
      trialEndsAt: '2026-12-20T21:00:00.000Z',
    ),
  )
  ..templates = FakeTemplatesAccess()
  ..followUp = FakeFollowUpAccess(
    list: [
      FollowUp(
        _student(2),
        absentInRow: 3,
        homework: (missed: 3, of: 4),
      ),
      FollowUp(_student(4), marks: (now: 61, before: 84)),
      FollowUp(_student(3), money: (months: 2, left: Money.parse('600.00'))),
    ],
    months: {
      '2026-11': {
        for (var i = 0; i < _names.length; i++)
          _id(100 + i): MonthRecord(
            classes: 8,
            absent: i % 3,
            late: i % 2,
            homework: 6,
            homeworkMissed: i % 4,
            exams: [
              ExamMark(
                title: 'امتحان شهر نوفمبر',
                date: '2026-11-25',
                percent: 87.5,
                score: Marks.parse('17.50'),
                of: Marks.parse('20.00'),
              ),
            ],
          ),
      },
    },
  )
  ..questionBank = FakeQuestionBankAccess(
    lessons: [lessonEntry(_id(400)), lessonEntry(_id(401), name: 'الفصل الثاني: الحركة الدائرية')],
    questions: [questionEntry(_id(500), lessonId: _id(400))],
  )
  ..exams = FakeExamsAccess(
    exams: [
      examEntry(_id(600), status: 'running', title: 'امتحان شهر ديسمبر'),
      examEntry(_id(601), title: 'امتحان الباب الأول'),
      examEntry(
        _id(602),
        kind: 'paper',
        title: 'امتحان الباب الثاني',
        groupId: _id(1),
        paperTotal: '20.00',
      ),
    ],
  )
  ..controls = FakeSyncControls(
    SyncSnapshot(
      status: status(pending: 1),
      pending: [
        QueuedCommand(
          commandId: _id(700),
          type: 'attendance.mark',
          createdAt: DateTime.utc(2026, 12, 4, 15),
        ),
      ],
      lastPullAt: DateTime.now().subtract(const Duration(minutes: 4)),
    ),
  )
  ..examResults = FakeExamResultsAccess([
    for (final (i, (score, pct)) in [
      ('20.00', '100.00'),
      ('19.00', '95.00'),
      ('17.50', '87.50'),
      ('9.00', '45.00'),
    ].indexed)
      ResultEntry(
        ExamResultRow.fromJson({
          ...resultJson(
            _id(100 + i),
            autoScore: score,
            total: '20.00',
            essaysTotal: 0,
            essayState: 'none',
          ),
          'examId': _id(600),
          'effectiveScore': score,
          'percentage': pct,
          'rank': i + 1,
        }),
        pending: i == 3,
      ),
    ResultEntry(
      ExamResultRow.fromJson({
        ...resultJson(
          _id(100),
          source: 'paper',
          autoScore: '17.50',
          total: '20.00',
          essaysTotal: 0,
          essayState: 'none',
        ),
        'examId': _id(602),
        'effectiveScore': '17.50',
        'percentage': '87.50',
      }),
      pending: true,
    ),
  ])
  ..examFiles = FakeExamFilesAccess();

final _owner = <String, String>{
  '01-home': '/home',
  '02-students': '/students',
  '03-student': '/students/${_id(101)}',
  '04-student-new': '/students/new',
  '05-groups': '/groups',
  '06-group-new': '/groups/new',
  '07-accounts': '/accounts',
  '08-more': '/more',
  '09-attendance': '/more/attendance',
  '10-homework': '/more/homework',
  '11-unpaid': '/more/unpaid',
  '12-conflicts': '/more/unpaid/conflicts',
  '13-registrations': '/more/registrations',
  '14-subscription': '/more/subscription',
  '16-employees': '/more/employees',
  '16b-activity': '/more/activity',
  '17-exams': '/more/exams',
  '18-exam-bank': '/more/exams/bank',
  '19-settings': '/more/settings',
  '20-calendar': '/more/settings/calendar',
  '21-alerts': '/alerts',
  '22-exam': '/more/exams/${_id(600)}',
  '23-exam-results': '/more/exams/${_id(600)}/results',
  '24-exam-new': '/more/exams/new',
  '25-exam-questions': '/more/exams/bank/questions',
  '26-question-new': '/more/exams/bank/questions/new',
  '27-report': '/more/reports',
  '27b-report-month': '/more/reports?view=month',
  '27c-report-invoices': '/more/reports?view=invoices',
  '28-group-extra': '/accounts/extra?group=${_id(1)}',
  '28-adjustments': '/more/unpaid/adjustments',
  '29-staff-new': '/more/employees/new',
  '33-sync': '/sync',
  '34-print-cards': '/students/print-cards',
  '35-profile': '/more/settings/profile',
  '36-teaching': '/more/settings/teaching',
  '37-billing-rules': '/more/settings/billing',
  '37b-pay-to': '/more/settings/pay-to',
  '38-links': '/more/settings/links',
  '38b-page': '/more/settings/page',
  '38c-page-words': '/more/settings/page/words',
  '39-notifications': '/more/settings/notifications',
  '45-group': '/groups/${_id(1)}',
  '46-group-edit': '/groups/${_id(1)}/edit',
  '47-import': '/students/import?group=${_id(1)}',
  '48-messages': '/more/whatsapp',
  '49-message-texts': '/more/whatsapp/templates',
  '50-tell-absent': '/more/whatsapp/send?to=absent',
  '51-remind': '/more/whatsapp/send?to=owing',
  '52-tell-group': '/more/whatsapp/send?to=group&group=${_id(1)}',
  '53-codes': '/more/whatsapp/send?to=codes',
  '54-marks': '/more/exams/${_id(602)}/paper',
  '55-marks-exam': '/more/exams/${_id(602)}',
  '56-result': '/more/exams/${_id(600)}/results/${_id(101)}',
  '57-pick-questions': '/more/exams/${_id(601)}/questions',
  '58-exam-edit': '/more/exams/${_id(601)}/edit',
  '59-lan': '/more/settings/lan',
  '60-exemptions': '/more/settings/exemptions',
  '82-data': '/more/settings/data',
  '92-follow-up': '/students/follow-up',
  '93-month-report': '/more/whatsapp/send?to=report',
};

Future<void> _show(
  WidgetTester tester,
  AuthState state,
  String location,
  String name,
) async {
  usePhone(tester);
  final auth = FakeAuthCubit(state);
  final router = buildRouter(auth: auth);
  await tester.pumpWidget(
    TeacherApp(
      router: router,
      auth: auth,
      sync: _sync(),
      staff: FakeStaffAccess([
        member(staffUuid1),
        member(staffUuid2, name: 'كريم عادل', role: 'assistant'),
      ])..log = sampleLog(),
      alerts: FakeAlertsAccess(
        unseen: 1,
        pages: [
          [alertItem('a1'), alertItem('a2', seen: true)],
        ],
      ),
      billing: FakeBillingAccess(
        info: subscriptionJson(status: 'trial', plan: 'pro', maxStudents: 400, maxAssistants: 5),
      ),
      accessCodes: FakeAccessCodes(),
      account: FakeAccountApi(),
    ),
  );
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
  router.go(location);
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
  await saveScreen(tester, name);
  expect(tester.takeException(), isNull);
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  setUpAll(loadBrandFonts);

  for (final MapEntry(key: name, value: location) in _owner.entries) {
    testWidgets('$name fits a small phone', (tester) async {
      await _show(tester, readyAs('owner'), location, name);
    });
  }

  for (final (name, location) in [
    ('30-login', '/login'),
    ('31-signup', '/signup'),
    ('32-forgot', '/forgot-password'),
  ]) {
    testWidgets('$name fits a small phone', (tester) async {
      await _show(tester, const AuthSignedOut(), location, name);
    });
  }

  // The platform admin writes the plans, so a name as long as the panel takes (30 letters) has to fit.
  testWidgets('44-plans fits a small phone', (tester) async {
    usePhone(tester);
    final billing = FakeBillingAccess(info: subscriptionJson(plan: 'basic'));
    billing.planList = [
      billing.planList.first,
      planOf('long', 'أكاديمية السناتر الكبيرة بفروع', '19999.50', '239994.00', null, 1000, recommended: true),
      billing.planList.last,
    ];
    await tester.pumpWidget(
      wrapApp(FakeAuthCubit(readyAs('owner')), SubscriptionPage(billing: billing)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('upgradeButton')));
    await tester.pumpAndSettle();
    await saveScreen(tester, '44-plans');
    expect(find.text('اختار أكاديمية السناتر الكبيرة بفروع'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // What the first teachers meet: the platform takes no payments and sends no mails yet.
  testWidgets('the first weeks fit a small phone', (tester) async {
    usePhone(tester);
    await tester.pumpWidget(
      wrapApp(
        FakeAuthCubit(readyAs('owner')),
        SubscriptionPage(
          billing: FakeBillingAccess(
            info: subscriptionJson(status: 'trial', plan: 'pro', maxStudents: 400, maxAssistants: 5, paid: false, paymentsOpen: false),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await saveScreen(tester, '86-subscription-closed');
    expect(tester.takeException(), isNull);

    final auth = FakeAuthCubit(const AuthSignedOut())
      ..resetAnswer = const AuthFailure.mailOff();
    final router = buildRouter(auth: auth);
    await tester.pumpWidget(TeacherApp(key: UniqueKey(), router: router, auth: auth));
    await tester.pumpAndSettle();
    router.go('/forgot-password');
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'ahmed@example.com');
    await tester.tap(find.text('ابعت'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('resetByHand')), findsOneWidget);
    await saveScreen(tester, '87-forgot-no-mail');
    expect(tester.takeException(), isNull);
  });

  testWidgets('an assistant who forgot his password', (tester) async {
    usePhone(tester);
    final auth = FakeAuthCubit(readyAs('owner'));
    final router = buildRouter(auth: auth);
    await tester.pumpWidget(
      TeacherApp(
        router: router,
        auth: auth,
        sync: _sync(),
        staff: FakeStaffAccess([member(staffUuid2, name: 'كريم عادل', role: 'assistant')]),
      ),
    );
    await tester.pumpAndSettle();
    router.go('/more/employees/$staffUuid2');
    await tester.pumpAndSettle();
    await saveScreen(tester, '88-staff-edit');
    await tester.tap(find.byKey(const Key('newPassword')));
    await tester.pumpAndSettle();
    await saveScreen(tester, '89-new-password');
    await tester.tap(find.byKey(const Key('newPasswordConfirm')));
    await tester.pumpAndSettle();
    await saveScreen(tester, '90-new-password-made');
    expect(tester.takeException(), isNull);
  });

  testWidgets('the end of the settings', (tester) async {
    usePhone(tester);
    final auth = FakeAuthCubit(readyAs('owner'));
    final router = buildRouter(auth: auth);
    await tester.pumpWidget(TeacherApp(router: router, auth: auth, sync: _sync()));
    await tester.pumpAndSettle();
    router.go('/more/settings');
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('privacyRow')), 200, scrollable: find.byType(Scrollable).last);
    await tester.pumpAndSettle();
    await saveScreen(tester, '91-settings-contact');
    expect(tester.takeException(), isNull);
  });

  // One frame in the middle of the moves that carry meaning, so a broken one shows up.
  testWidgets('motion: mark all, collect a payment', (tester) async {
    usePhone(tester);
    final auth = FakeAuthCubit(readyAs('owner'));
    final router = buildRouter(auth: auth);
    await tester.pumpWidget(TeacherApp(router: router, auth: auth, sync: _sync()));
    await tester.pumpAndSettle();
    router.go('/more/attendance');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('restPresent')));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    await saveScreen(tester, '40-all-present-mid');
    await tester.pumpAndSettle();
    await saveScreen(tester, '41-all-present');
    expect(tester.takeException(), isNull);
    router.go('/students/${_id(101)}');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('headerCollect')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('fillRemaining')));
    await tester.pumpAndSettle();
    await saveScreen(tester, '42-collect');
    await tester.tap(find.byKey(const Key('collectConfirm')));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 80));
    }
    expect(find.byKey(const Key('collectSaved')), findsOneWidget);
    await saveScreen(tester, '43-collected');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('collectSaved')), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  Future<GoRouter> start(
    WidgetTester tester, {
    FakeSyncAccess? sync,
    String location = '/home',
    AppUpdates? updates,
    FakeAccessCodes? accessCodes,
  }) async {
    usePhone(tester);
    final auth = FakeAuthCubit(readyAs('owner'));
    final router = buildRouter(auth: auth);
    await tester.pumpWidget(
      TeacherApp(
        router: router,
        auth: auth,
        sync: sync ?? _sync(),
        scannerFactory: FakeQrScanner.new,
        updates: updates,
        accessCodes: accessCodes,
      ),
    );
    await tester.pumpAndSettle();
    router.go(location);
    await tester.pumpAndSettle();
    return router;
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  Finder box(String key) => find.descendant(
    of: find.byKey(Key(key)),
    matching: find.byType(TextField),
    matchRoot: true,
  );

  testWidgets('the door: a name, what is owed, who is next', (tester) async {
    await start(tester, location: '/more/attendance/scan');
    await saveScreen(tester, '61-door');
    await tester.enterText(box('manualCode'), 'عمر');
    await tester.pumpAndSettle();
    await saveScreen(tester, '62-door-name');
    await tester.tap(find.text('عمر طارق عبد العزيز السيد'));
    await tester.pumpAndSettle();
    await saveScreen(tester, '63-door-owes');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a group by tapping: grade, day, hour', (tester) async {
    final router = await start(tester, location: '/groups/new');
    await tapKey(tester, 'slotDay:saturday');
    await saveScreen(tester, '64-hour');
    await tapKey(tester, 'hour:5');
    await tapKey(tester, 'saveSlot');
    await tapKey(tester, 'slotDay:tuesday');
    await saveScreen(tester, '65-group-filled');
    router.go('/more/exams/new');
    await tester.pumpAndSettle();
    await tapKey(tester, 'examDate');
    await saveScreen(tester, '66-day');
    expect(tester.takeException(), isNull);
  });

  testWidgets('what a class was about, and changing one', (tester) async {
    final router = await start(tester, location: '/groups/${_id(1)}');
    await saveScreen(tester, '94-group-classes');
    router.go('/groups/${_id(1)}/classes');
    await tester.pumpAndSettle();
    await saveScreen(tester, '95-all-classes');
    await tapKey(tester, 'coming:2026-12-19:17:00');
    await saveScreen(tester, '96-change-class');
    await tapKey(tester, 'plan:moved');
    await tapKey(tester, 'near:2026-12-06');
    await saveScreen(tester, '97-move-class');
    await tapKey(tester, 'closeSheet');
    router.go('/more/homework?group=${_id(1)}');
    await tester.pumpAndSettle();
    await saveScreen(tester, '98-homework');
    for (final (i, s) in [
      (0, 'done'),
      (2, 'not_done'),
      (4, 'not_submitted'),
      (6, 'late'),
    ]) {
      await tapKey(tester, 'mark:${_id(100 + i)}:$s');
    }
    await saveScreen(tester, '99-homework-marked');
    await tapKey(tester, 'openLog');
    await saveScreen(tester, '99b-class-log');
    await tester.enterText(box('logTopic'), 'العجلة المركزية');
    await tester.enterText(box('logHomework'), 'صفحة 44 من 1 لـ8');
    await tester.pumpAndSettle();
    await tapKey(tester, 'saveLog');
    await tester.ensureVisible(find.byKey(const Key('classLog')));
    await tester.pumpAndSettle();
    await saveScreen(tester, '99c-class-written');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('the drawer, the month and an expense', (tester) async {
    final router = await start(tester, location: '/more/reports');
    Future<void> down(Finder to) async {
      await tester.scrollUntilVisible(
        to,
        160,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
    }

    await down(find.text('الدفعات (5)'));
    await tester.drag(find.byType(ListView).last, const Offset(0, -900));
    await tester.pumpAndSettle();
    await saveScreen(tester, '101-day-payments');
    router.go('/more/reports?view=month');
    await tester.pumpAndSettle();
    await tapKey(tester, 'report:month');
    await down(find.text('اتحصّل إزاي'));
    await saveScreen(tester, '102-month-spent');
    await tester.drag(find.byType(ListView).last, const Offset(0, -900));
    await tester.pumpAndSettle();
    await saveScreen(tester, '103-month-days');
    await tapKey(tester, 'report:day');
    await tester.scrollUntilVisible(
      find.byKey(const Key('addExpense')),
      120,
      scrollable: find.byType(Scrollable).last,
    );
    await tapKey(tester, 'addExpense');
    await tester.enterText(box('expenseAmount'), '85');
    await tapKey(tester, 'category:printing');
    await saveScreen(tester, '104-expense');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a booklet on a whole group', (tester) async {
    final router = await start(
      tester,
      location: '/accounts/extra?group=${_id(1)}',
    );
    await tapKey(tester, 'recent:ملزمة الباب التاني');
    await saveScreen(tester, '105-extra-typed');
    await tester.drag(find.byType(ListView).last, const Offset(0, -900));
    await tester.pumpAndSettle();
    await saveScreen(tester, '106-extra-who');
    await tapKey(tester, 'saveExtra');
    await tester.pump(const Duration(seconds: 2));
    await saveScreen(tester, '107-extra-done');
    router.go('/accounts');
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(Key('removeExtra:${_id(902)}')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await saveScreen(tester, '108-extra-invoice');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a pasted list, and who is paying', (tester) async {
    final router = await start(
      tester,
      location: '/students/import?group=${_id(1)}',
    );
    await tester.enterText(
      box('studentLines'),
      'كريم مصطفى 01012345678\nنور هاني 01112345678\nأحمد علي محمود',
    );
    await tester.pumpAndSettle();
    await saveScreen(tester, '67-import-typed');
    router.go('/more/unpaid');
    await tester.pumpAndSettle();
    await tester.enterText(box('unpaidSearch'), 'احمد');
    await tester.pumpAndSettle();
    await saveScreen(tester, '68-who-pays');
    expect(tester.takeException(), isNull);
  });

  testWidgets('the family tab, while guardians are asked for their consent', (
    tester,
  ) async {
    final codes = FakeAccessCodes(devices: [device('d1')])
      ..consentStatus = 'none'
      ..withoutConsent = {_id(101), _id(102)};
    await start(tester, location: '/more/whatsapp', accessCodes: codes);
    await saveScreen(tester, '77-messages-consent');
    Future<void> family(String status, String name) async {
      codes.consentStatus = status;
      await tester.pumpWidget(const SizedBox());
      await start(tester, location: '/students/${_id(101)}', accessCodes: codes);
      await tester.ensureVisible(find.text('العائلة'));
      await tester.tap(find.text('العائلة'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('consentCard')));
      await tester.pumpAndSettle();
      await saveScreen(tester, name);
    }

    await family('none', '78-family-asked');
    await tapKey(tester, 'paperConsent');
    await saveScreen(tester, '79-family-paper');
    await tester.enterText(box('guardianName'), 'طارق عبد العزيز السيد');
    await tapKey(tester, 'savePaperConsent');
    await family('given', '80-family-agreed');
    await family('withdrawn', '81-family-took-back');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('deleting a student, and asking to be erased', (tester) async {
    await start(tester, location: '/students/${_id(101)}');
    await tapKey(tester, 'deleteStudent');
    await tapKey(tester, 'eraseToo');
    await saveScreen(tester, '83-delete-student');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('an exam runs while the teacher looks at something else', (
    tester,
  ) async {
    final server = FakeLanServer()
      ..isRunning = true
      ..examStarted = true
      ..examId = fakeExamId
      ..sessionInfos = [session(_id(101), 'أحمد علي محمود')];
    final exam = ExamServerCubit(server: server, exams: FakeExamsAccess());
    addTearDown(exam.close);
    await start(tester, location: '/students', sync: _sync()..examControl = exam);
    await saveScreen(tester, '84-exam-strip');
    server.sessionInfos = [
      session(_id(101), 'أحمد علي محمود', hand: true),
      session(_id(102), 'منى سعيد إبراهيم', pending: true),
    ];
    exam.syncFromServer();
    await tester.pumpAndSettle();
    await saveScreen(tester, '85-exam-strip-asking');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a newer version is out', (tester) async {
    final updates = AppUpdates(
      app: 'teacher',
      build: 0,
      site: Uri.parse('https://mudarris.online'),
    )..offerForTest(const AppUpdate(version: '1.0.1', required: false));
    await start(tester, updates: updates);
    await saveScreen(tester, '73-home-update');
    updates.offerForTest(const AppUpdate(version: '1.0.2', required: true));
    await tester.pumpAndSettle();
    expect(find.text('النسخة دي قديمة ولازم تتحدّث'), findsOneWidget);
    await saveScreen(tester, '74-home-update-now');
    expect(tester.takeException(), isNull);
  });

  testWidgets('the first run', (tester) async {
    await start(
      tester,
      sync: _sync()
        ..profile = FakeProfileAccess(
          profileJson(name: 'أحمد حسن', subjects: const [], grades: const []),
        ),
    );
    await saveScreen(tester, '70-start-name');
    await tapKey(tester, 'onboardingNext');
    await tapKey(tester, 'subject:رياضيات');
    await tapKey(tester, 'grade:3rd_secondary');
    await saveScreen(tester, '71-start-work');
    await tapKey(tester, 'onboardingNext');
    await saveScreen(tester, '72-start-billing');
    expect(tester.takeException(), isNull);
  });
}
