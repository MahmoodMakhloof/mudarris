// The pictures of the app on mudarris.online (apps/web/public/app): the real screens over made-up data.
// Run: SCREENS_DIR=<dir> flutter test test/screens/site_shots_test.dart, then save each PNG there as WebP (quality 86).
// Without SCREENS_DIR it only checks that the screens hold a full class.
//
// The day is a fixed Tuesday, twenty minutes into the first class: the same day the family app's picture is of.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_teacher/app/app.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/core/tenant_clock.dart';
import 'package:mudarris_teacher/data/repos/exam_results_repository.dart';
import 'package:mudarris_teacher/data/repos/follow_up_repository.dart';
import 'package:mudarris_teacher/data/repos/groups_repository.dart';
import 'package:mudarris_teacher/data/repos/students_repository.dart';

import '../support/fake_alerts.dart';
import '../support/fake_attendance.dart';
import '../support/fake_auth_cubit.dart';
import '../support/fake_billing.dart';
import '../support/fake_exam_results.dart';
import '../support/fake_exams.dart';
import '../support/fake_follow_up.dart';
import '../support/fake_groups.dart';
import '../support/fake_homework.dart';
import '../support/fake_money.dart';
import '../support/fake_profile.dart';
import '../support/fake_registrations.dart';
import '../support/fake_results.dart';
import '../support/fake_students.dart';
import '../support/fake_sync.dart';
import '../support/screen_shot.dart';

String _id(int n) => '00000000-0000-4000-8000-${n.toString().padLeft(12, '0')}';

const _first = [
  'يوسف',
  'مريم',
  'عمر',
  'سلمى',
  'كريم',
  'حبيبة',
  'نور',
  'جنى',
  'زياد',
  'ملك',
];
const _last = [
  'أحمد',
  'خالد',
  'حسام',
  'وائل',
  'مصطفى',
  'سامح',
  'علاء',
  'محمود',
];

const _today = '2026-12-22';
const _month = '2026-12';

void main() {
  setUpAll(loadBrandFonts);
  setUp(() => phoneClock = () => DateTime.utc(2026, 12, 22, 14, 20));
  tearDown(() => phoneClock = DateTime.now);

  testWidgets('pictures for the site', (tester) async {
    usePhone(tester);
    // Real shadows, not the test's outlines.
    debugDisableShadows = false;
    GroupEntry group(
      int n,
      String name,
      MdAccent c,
      String grade,
      List<(String, String)> slots,
    ) => GroupEntry(
      GroupRow.fromJson({
        ...groupJson(_id(n), name: name, color: colorToHex(c.color)),
        'gradeYear': grade,
        'pricePerMonth': '450.00',
        'schedule': [
          for (final (d, t) in slots)
            {
              'day': d,
              'time': t,
              'durationMinutes': 90,
              'location': 'سنتر النور',
            },
        ],
      }),
      pending: false,
    );

    final groups = [
      group(1, 'تالتة ثانوي، السبت والتلات', MdAccent.blue, '3rd_secondary', [
        ('saturday', '16:00'),
        ('tuesday', '16:00'),
      ]),
      group(2, 'تالتة ثانوي، الأحد والأربع', MdAccent.cyan, '3rd_secondary', [
        ('sunday', '17:00'),
        ('wednesday', '17:30'),
      ]),
      group(3, 'تانية ثانوي، السبت والتلات', MdAccent.orange, '2nd_secondary', [
        ('saturday', '18:30'),
        ('tuesday', '18:30'),
      ]),
      group(4, 'تانية ثانوي، الاتنين والخميس', MdAccent.navy, '2nd_secondary', [
        ('monday', '16:00'),
        ('thursday', '16:00'),
      ]),
      group(5, 'أولى ثانوي، الأحد والأربع', MdAccent.pink, '1st_secondary', [
        ('sunday', '19:30'),
        ('wednesday', '19:30'),
      ]),
    ];
    final marks = [
      for (var i = 0; i < 24; i++)
        attendanceEntry(
          _id(100 + i),
          _id(1),
          _today,
          i == 2 || i == 9
              ? AttendanceStatus.late
              : i == 5
              ? AttendanceStatus.absent
              : AttendanceStatus.present,
        ),
    ];
    final attendance = FakeAttendanceAccess(
      todayValue: _today,
      initial: [
        for (final (d, s) in [
          ('$_month-01', AttendanceStatus.present),
          ('$_month-02', AttendanceStatus.absent),
          ('$_month-03', AttendanceStatus.present),
          ('$_month-04', AttendanceStatus.present),
        ])
          attendanceEntry(_id(100), _id(1), d, s),
      ],
    );
    const titles = [
      'امتحان الشهر',
      'الفصل التاني',
      'امتحان الشهر',
      'الفصل الأول',
      'مراجعة',
      'الباب الأول',
    ];

    final sync = FakeSyncAccess()
      ..profile = FakeProfileAccess(profileJson(name: 'أحمد حسن'))
      ..groups = FakeGroupsAccess(groups)
      ..students = FakeStudentsAccess([
        for (var i = 0; i < 28; i++)
          StudentEntry(
            StudentRow.fromJson(
              studentJson(
                _id(100 + i),
                name: '${_first[i % 10]} ${_last[(i * 3) % 8]}',
                groupId: _id(1),
                cardCode: '${1042 + i}',
                parentPhone: '01000000000',
              ),
            ),
            pending: false,
          ),
      ])
      ..attendance = attendance
      ..exams = FakeExamsAccess(
        exams: [
          for (final (i, t) in titles.indexed)
            examEntry(_id(600 + i), title: t),
        ],
      )
      ..homework = FakeHomeworkAccess()
      ..money = FakeMoneyAccess(
        initial: [
          for (var i = 0; i < 110; i++)
            if (i != 2)
              invoiceView(
                _id(100 + i),
                _month,
                net: '400.00',
                collected: '400.00',
                status: 'paid',
              ),
          for (var i = 0; i < 12; i++)
            invoiceView(
              _id(300 + i),
              _month,
              net: '450.00',
              collected: '300.00',
              status: 'partial',
            ),
          for (var i = 0; i < 18; i++)
            invoiceView(_id(400 + i), _month, net: '400.00'),
          invoiceView(
            _id(102),
            _month,
            net: '450.00',
            collected: '300.00',
            status: 'partial',
          ),
        ],
      )
      ..registrations = FakeRegistrationsAccess([registrationRow(_id(900))])
      ..billingSummary = FakeBillingSummaryAccess(summaryOf(plan: 'pro'))
      ..examResults = FakeExamResultsAccess([
        for (final (i, (score, pct)) in [
          ('18.00', '90.00'),
          ('16.00', '80.00'),
          ('16.00', '80.00'),
          ('13.00', '65.00'),
          ('15.00', '75.00'),
          ('14.00', '70.00'),
        ].indexed)
          ResultEntry(
            ExamResultRow.fromJson({
              ...resultJson(
                _id(100),
                autoScore: score,
                total: '20.00',
                essaysTotal: 0,
                essayState: 'none',
              ),
              'examId': _id(600 + i),
              'effectiveScore': score,
              'percentage': pct,
              'rank': i == 0 ? 4 : null,
            }),
            pending: false,
          ),
      ]);

    StudentRow of(int i) => StudentRow.fromJson(
      studentJson(
        _id(100 + i),
        name: '${_first[i % 10]} ${_last[(i * 3) % 8]}',
        groupId: _id(1),
        parentPhone: '01000000000',
      ),
    );
    sync.followUp = FakeFollowUpAccess(
      list: [
        FollowUp(of(5), absentInRow: 3, homework: (missed: 3, of: 4)),
        FollowUp(of(3), marks: (now: 61, before: 84)),
        FollowUp(of(8), homework: (missed: 4, of: 4)),
        FollowUp(of(2), money: (months: 2, left: Money.parse('600.00'))),
        FollowUp(of(6), absentInRow: 2),
        FollowUp(of(9), marks: (now: 47, before: null)),
      ],
    );

    final auth = FakeAuthCubit(readyAs('owner'));
    final router = buildRouter(auth: auth);
    await tester.pumpWidget(
      TeacherApp(
        router: router,
        auth: auth,
        sync: sync,
        alerts: FakeAlertsAccess(pages: const [[]]),
      ),
    );
    await tester.pumpAndSettle();
    await saveScreen(tester, 'home');
    router.go('/students/follow-up');
    await tester.pumpAndSettle();
    await saveScreen(tester, 'follow-up');
    attendance.entries.addAll(marks);
    router.go('/more/attendance?group=${_id(1)}');
    await tester.pumpAndSettle();
    await saveScreen(tester, 'attendance');
    router.go('/groups');
    await tester.pumpAndSettle();
    await saveScreen(tester, 'groups');
    router.go('/students/${_id(100)}');
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(MdSectionTabs),
        matching: find.text('الامتحانات'),
      ),
    );
    await tester.pumpAndSettle();
    await saveScreen(tester, 'student');
    router.go('/students/${_id(102)}');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('headerCollect')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('fillRemaining')));
    await tester.pumpAndSettle();
    await saveScreen(tester, 'collect');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
    debugDisableShadows = true;
  });
}
