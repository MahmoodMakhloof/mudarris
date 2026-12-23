// Every main screen of the teacher app on a small phone with the real fonts, through the real router and shell over
// fakes. Fails when a screen throws or overflows. With SCREENS_DIR set it also writes one PNG per screen (the
// `screens` workflow uploads them).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/app/app.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/data/repos/groups_repository.dart';
import 'package:mudarris_teacher/data/repos/students_repository.dart';
import 'package:mudarris_teacher/features/auth/auth_cubit.dart';
import 'package:mudarris_teacher/features/subscription/subscription_page.dart';

import '../support/fake_alerts.dart';
import '../support/fake_attendance.dart';
import '../support/fake_auth_cubit.dart';
import '../support/fake_billing.dart';
import '../support/fake_exam_results.dart';
import '../support/fake_exams.dart';
import '../support/fake_groups.dart';
import '../support/fake_homework.dart';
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

final _groups = [
  GroupEntry(
    GroupRow.fromJson(groupJson(_id(1), name: 'ثالثة ثانوي – السبت')),
    pending: false,
  ),
  GroupEntry(
    GroupRow.fromJson(
      groupJson(_id(2), name: 'تانية ثانوي – سنتر النور', color: '#2A4B8D'),
    ),
    pending: false,
  ),
];

FakeSyncAccess _sync() => FakeSyncAccess()
  ..profile = FakeProfileAccess(profileJson(name: 'أحمد حسن'))
  ..groups = FakeGroupsAccess(_groups)
  ..students = FakeStudentsAccess([
    for (final (i, n) in _names.indexed)
      StudentEntry(
        StudentRow.fromJson(
          studentJson(
            _id(100 + i),
            name: n,
            groupId: _id(1 + i % 2),
            parentPhone: '01012345678',
          ),
        ),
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
  ..money = (FakeMoneyAccess(
    initial: [
      invoiceView(_id(100), '2026-12', collected: '300.00', status: 'paid'),
      invoiceView(
        _id(101),
        '2026-12',
        collected: '120.00',
        status: 'partial',
        overdue: true,
      ),
      invoiceView(_id(102), '2026-12'),
      invoiceView(_id(104), '2026-12', overdue: true),
    ],
  )..conflicts = [conflictRow(_id(101))])
  ..registrations = FakeRegistrationsAccess([
    registrationRow(_id(300)),
    registrationRow(_id(301), name: 'كريم مصطفى عبد الحميد'),
  ])
  ..billingSummary = FakeBillingSummaryAccess(
    summaryOf(
      status: 'trial',
      plan: 'pro',
      trialEndsAt: '2026-12-20T21:00:00.000Z',
    ),
  )
  ..templates = FakeTemplatesAccess()
  ..questionBank = FakeQuestionBankAccess(
    lessons: [lessonEntry(_id(400)), lessonEntry(_id(401), name: 'الفصل الثاني: الحركة الدائرية')],
    questions: [questionEntry(_id(500), lessonId: _id(400))],
  )
  ..exams = FakeExamsAccess(
    exams: [
      examEntry(_id(600), status: 'running', title: 'امتحان شهر ديسمبر'),
      examEntry(_id(601), title: 'امتحان الباب الأول'),
    ],
  )
  ..examResults = FakeExamResultsAccess()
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
  '15-whatsapp': '/more/whatsapp',
  '16-employees': '/more/employees',
  '17-exams': '/more/exams',
  '18-exam-bank': '/more/exams/bank',
  '19-settings': '/more/settings',
  '20-calendar': '/more/settings/calendar',
  '21-alerts': '/alerts',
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
      ]),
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

  // One frame in the middle of the moves that carry meaning, so a broken one shows up.
  testWidgets('motion: mark all, collect a payment', (tester) async {
    usePhone(tester);
    final auth = FakeAuthCubit(readyAs('owner'));
    final router = buildRouter(auth: auth);
    await tester.pumpWidget(TeacherApp(router: router, auth: auth, sync: _sync()));
    await tester.pumpAndSettle();
    router.go('/more/attendance');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('markAllPresent')));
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
}
