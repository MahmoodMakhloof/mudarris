import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_teacher/app/app.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/data/repos/attendance_repository.dart';
import 'package:mudarris_teacher/data/repos/groups_repository.dart';
import 'package:mudarris_teacher/data/repos/money_repository.dart';
import 'package:mudarris_teacher/data/repos/students_repository.dart';
import 'package:mudarris_teacher/features/attendance/roll_call_page.dart';
import 'package:mudarris_teacher/features/attendance/scan_page.dart';
import 'package:mudarris_teacher/features/students/student_detail_page.dart';
import 'package:mudarris_teacher/features/students/student_tabs.dart';
import 'package:mudarris_teacher/features/students/tabs/attendance_tab.dart';

import '../../support/fake_attendance.dart';
import '../../support/fake_auth_cubit.dart';
import '../../support/fake_groups.dart';
import '../../support/fake_money.dart';
import '../../support/fake_students.dart';
import '../../support/fake_sync.dart';
import '../../support/pump_app.dart';

const _s1 = '00000000-0000-4000-8000-0000000000a1';
const _s2 = '00000000-0000-4000-8000-0000000000a2';
const _g1 = '00000000-0000-4000-8000-000000000001';
const _today = '2026-12-04';
const _g2 = '00000000-0000-4000-8000-000000000002';

Widget app(
  Widget page, {
  String role = 'owner',
  List<String> perms = const [],
}) => wrapApp(FakeAuthCubit(readyAs(role, perms)), page);

FakeStudentsAccess roster() => FakeStudentsAccess([
  StudentEntry(
    StudentRow.fromJson(
      studentJson(_s1, name: 'أحمد', groupId: _g1, cardCode: 'ABCD2345'),
    ),
    pending: false,
  ),
  StudentEntry(
    StudentRow.fromJson(
      studentJson(_s2, name: 'منى', groupId: _g1, cardCode: 'WXYZ2345'),
    ),
    pending: false,
  ),
]);

FakeGroupsAccess groups() => FakeGroupsAccess([
  GroupEntry(
    GroupRow.fromJson(groupJson(_g1, name: 'ثالثة ثانوي')),
    pending: false,
  ),
]);

void main() {
  group('scan page', () {
    late FakeQrScanner scanner;
    late FakeAttendanceAccess attendance;

    late FakeMoneyAccess money;

    Future<void> open(
      WidgetTester tester, {
      String role = 'owner',
      List<String> perms = const [],
      List<InvoiceView> invoices = const [],
    }) async {
      tallScreen(tester);
      scanner = FakeQrScanner();
      attendance = FakeAttendanceAccess();
      money = FakeMoneyAccess(initial: invoices);
      final students = roster();
      await tester.pumpWidget(
        app(
          ScanPage(
            attendance: attendance,
            resolver: ScanResolver(students),
            scannerFactory: () => scanner,
            students: students,
            money: money,
          ),
          role: role,
          perms: perms,
        ),
      );
      await tester.pumpAndSettle();
    }

    final manual = find.descendant(
      of: find.byKey(const Key('manualCode')),
      matching: find.byType(TextField),
    );

    testWidgets('a student card marks present today in the profile timezone', (
      tester,
    ) async {
      await open(tester);
      scanner.scan('abcd2345');
      await tester.pumpAndSettle();
      expect(attendance.marked, [(_s1, _g1, _today, AttendanceStatus.present)]);
      expect(find.text('أحمد'), findsOneWidget);
      expect(find.byKey(const Key('scanOk')), findsOneWidget);
    });

    testWidgets('late mode marks late', (tester) async {
      await open(tester);
      await tester.tap(find.byKey(const Key('mode:late')));
      await tester.pump();
      scanner.scan('WXYZ2345');
      await tester.pumpAndSettle();
      expect(attendance.marked.single.$4, AttendanceStatus.late);
    });

    testWidgets(
      'an access-code URL is rejected with the message, nothing marked',
      (tester) async {
        await open(tester);
        scanner.scan('https://mudarris.online/k/ABCD-EFGH-JKMN');
        await tester.pumpAndSettle();
        expect(find.text('هذا ليس كارت طالب'), findsOneWidget);
        expect(attendance.marked, isEmpty);
      },
    );

    testWidgets('an unknown card says so and marks nothing', (tester) async {
      await open(tester);
      scanner.scan('QQQQ2345');
      await tester.pumpAndSettle();
      expect(find.text('لا يوجد طالب بهذا الكارت'), findsOneWidget);
      expect(attendance.marked, isEmpty);
    });

    testWidgets('an inactive or suspended student is refused and not marked', (
      tester,
    ) async {
      scanner = FakeQrScanner();
      attendance = FakeAttendanceAccess();
      final students = FakeStudentsAccess([
        for (final (id, card, st) in [
          (_s1, 'ABCD2345', 'inactive'),
          (_s2, 'WXYZ2345', 'suspended'),
        ])
          StudentEntry(
            StudentRow.fromJson(
              studentJson(id, groupId: _g1, cardCode: card, status: st),
            ),
            pending: false,
          ),
      ]);
      await tester.pumpWidget(
        app(
          ScanPage(
            attendance: attendance,
            resolver: ScanResolver(students),
            scannerFactory: () => scanner,
          ),
        ),
      );
      await tester.pumpAndSettle();
      scanner.scan('ABCD2345');
      await tester.pumpAndSettle();
      expect(
        find.text('هذا الطالب غير نشط، ولا يمكن تسجيل حضوره'),
        findsOneWidget,
      );
      scanner.scan('WXYZ2345');
      await tester.pumpAndSettle();
      expect(attendance.marked, isEmpty);
    });

    testWidgets('the same card twice in a row marks once', (tester) async {
      await open(tester);
      scanner.scan('ABCD2345');
      await tester.pumpAndSettle();
      scanner.scan('ABCD2345');
      await tester.pumpAndSettle();
      expect(attendance.marked, hasLength(1));
    });

    testWidgets('a typed code works like a scan', (tester) async {
      await open(tester);
      await tester.enterText(manual, 'wxyz2345');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(attendance.marked.single.$1, _s2);
    });

    testWidgets('who forgot the card is found by name, however it is spelled', (
      tester,
    ) async {
      await open(tester);
      await tester.enterText(manual, 'احم');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pick:$_s2')), findsNothing);
      await tester.tap(find.byKey(const Key('pick:$_s1')));
      await tester.pumpAndSettle();
      expect(attendance.marked.single.$1, _s1);
      expect(find.byKey(const Key('pick:$_s1')), findsNothing);
      expect(find.text('سجّلت 1، شوف مين غايب'), findsOneWidget);
    });

    testWidgets('a student who owes can pay at the door', (tester) async {
      await open(
        tester,
        invoices: [
          invoiceView(_s1, '2026-12', collected: '50.00'),
          invoiceView(_s1, '2026-11'),
          invoiceView(_s2, '2026-12', collected: '300.00', status: 'paid'),
        ],
      );
      scanner.scan('WXYZ2345');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('scanOwes')), findsNothing);
      scanner.scan('ABCD2345');
      await tester.pumpAndSettle();
      expect(find.text('عليه 550 ج.م'), findsOneWidget);
      await tester.tap(find.byKey(const Key('collectAtDoor')));
      await tester.pumpAndSettle();
      // No scan goes through behind the sheet.
      scanner.scan('WXYZ2345');
      await tester.pumpAndSettle();
      expect(attendance.marked, hasLength(2));
      await tester.tap(find.byKey(const Key('collectConfirm')));
      await tester.pumpAndSettle();
      // The oldest month first, all of it.
      expect(money.collected.single.month, '2026-11');
      expect(money.collected.single.amount, '300.00');
      expect(find.text('عليه 250 ج.م'), findsOneWidget);
    });

    testWidgets('what is owed needs view_invoices, collecting its own', (
      tester,
    ) async {
      final owed = [invoiceView(_s1, '2026-12')];
      await open(
        tester,
        role: 'assistant',
        perms: const ['mark_attendance'],
        invoices: owed,
      );
      scanner.scan('ABCD2345');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('scanOk')), findsOneWidget);
      expect(find.byKey(const Key('scanOwes')), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await open(
        tester,
        role: 'assistant',
        perms: const ['mark_attendance', 'view_invoices'],
        invoices: owed,
      );
      scanner.scan('ABCD2345');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('scanOwes')), findsOneWidget);
      expect(find.byKey(const Key('collectAtDoor')), findsNothing);
    });

    testWidgets('without mark_attendance nothing is scanned (fails closed)', (
      tester,
    ) async {
      await open(tester, role: 'assistant', perms: const ['view_attendance']);
      expect(find.byKey(const Key('fakeCamera')), findsNothing);
      scanner.scan('ABCD2345');
      await tester.pumpAndSettle();
      expect(attendance.marked, isEmpty);
    });

    testWidgets('leaving the page releases the camera', (tester) async {
      await open(tester);
      await tester.pumpWidget(const SizedBox());
      expect(scanner.disposed, isTrue);
    });
  });

  group('roll call', () {
    late FakeAttendanceAccess attendance;

    Future<void> open(
      WidgetTester tester, {
      String role = 'owner',
      List<String> perms = const [],
      String? initialDate,
      List<AttendanceEntry>? marks,
    }) async {
      tallScreen(tester);
      attendance = FakeAttendanceAccess(initial: marks);
      await tester.pumpWidget(
        app(
          RollCallPage(
            attendance: attendance,
            students: roster(),
            groups: groups(),
            initialDate: initialDate,
          ),
          role: role,
          perms: perms,
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      'lists the group and marks present, absent, late; tap again clears',
      (tester) async {
        await open(tester);
        expect(find.text('أحمد'), findsOneWidget);
        await tester.tap(find.byKey(const Key('mark:$_s1:present')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('mark:$_s2:absent')));
        await tester.pumpAndSettle();
        expect(attendance.marked, [
          (_s1, _g1, _today, AttendanceStatus.present),
          (_s2, _g1, _today, AttendanceStatus.absent),
        ]);
        await tester.tap(find.byKey(const Key('mark:$_s1:present')));
        await tester.pumpAndSettle();
        expect(attendance.cleared, [(_s1, _g1, _today)]);
      },
    );

    testWidgets('the summary counts the unmarked and mark-all fills them', (
      tester,
    ) async {
      await open(
        tester,
        marks: [attendanceEntry(_s1, _g1, _today, AttendanceStatus.late)],
      );
      expect(find.byKey(const Key('restPresent')), findsOneWidget);
      expect(find.textContaining('1'), findsWidgets);
      await tester.tap(find.byKey(const Key('restPresent')));
      await tester.pumpAndSettle();
      // Only the unmarked student is touched; the late one stays late.
      expect(attendance.marked, [(_s2, _g1, _today, AttendanceStatus.present)]);
      expect(find.byKey(const Key('restPresent')), findsNothing);
    });

    testWidgets('after the ones who came, the rest are absent in one tap', (
      tester,
    ) async {
      await open(tester);
      // Nobody yet: «everyone came» is the only shortcut.
      expect(find.byKey(const Key('restAbsent')), findsNothing);
      expect(find.text('الكل حاضر'), findsOneWidget);
      await tester.tap(find.byKey(const Key('mark:$_s1:present')));
      await tester.pumpAndSettle();
      MdButton button(String key) =>
          tester.widget<MdButton>(find.byKey(Key(key)));
      expect(button('restAbsent').kind, MdButtonKind.primary);
      expect(button('restPresent').kind, MdButtonKind.ghost);
      await tester.tap(find.byKey(const Key('restAbsent')));
      await tester.pumpAndSettle();
      expect(attendance.marked.last, (
        _s2,
        _g1,
        _today,
        AttendanceStatus.absent,
      ));
      expect(find.text('اتسجّل غياب 1'), findsOneWidget);
      // What comes next is their parents.
      expect(find.byKey(const Key('tellAbsent')), findsOneWidget);
      expect(find.byKey(const Key('restAbsent')), findsNothing);
    });

    testWidgets(
      'after the absent ones, the button that leads is the rest came',
      (tester) async {
        await open(
          tester,
          marks: [attendanceEntry(_s1, _g1, _today, AttendanceStatus.absent)],
        );
        expect(
          tester.widget<MdButton>(find.byKey(const Key('restPresent'))).kind,
          MdButtonKind.primary,
        );
      },
    );

    testWidgets('mark-all can be undone from its message', (tester) async {
      await open(tester);
      await tester.tap(find.byKey(const Key('restPresent')));
      await tester.pumpAndSettle();
      expect(attendance.marked, hasLength(2));
      await tester.tap(find.text('تراجع'));
      await tester.pumpAndSettle();
      expect(attendance.cleared, hasLength(2));
      expect(find.byKey(const Key('restPresent')), findsOneWidget);
    });

    testWidgets('tomorrow plus 1 is refused in the UI before enqueueing', (
      tester,
    ) async {
      await open(tester, initialDate: '2026-12-06');
      await tester.tap(find.byKey(const Key('mark:$_s1:present')));
      await tester.pumpAndSettle();
      expect(find.text('لا يمكن التسجيل لتاريخ بعد الغد'), findsOneWidget);
      expect(attendance.marked, isEmpty);
    });

    testWidgets('the next-day arrow stops at tomorrow', (tester) async {
      await open(tester);
      await tester.tap(find.byKey(const Key('nextDay')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('date:2026-12-05')), findsOneWidget);
      await tester.tap(find.byKey(const Key('nextDay')));
      await tester.pumpAndSettle();
      expect(find.text('لا يمكن التسجيل لتاريخ بعد الغد'), findsOneWidget);
      expect(find.byKey(const Key('date:2026-12-05')), findsOneWidget);
      expect(attendance.marked, isEmpty);
    });

    testWidgets('switching groups resets the roster and marks at once', (
      tester,
    ) async {
      tallScreen(tester);
      attendance = FakeAttendanceAccess(
        initial: [attendanceEntry(_s1, _g1, _today, AttendanceStatus.present)],
      );
      final gate = Completer<void>();
      final two = FakeGroupsAccess([
        GroupEntry(
          GroupRow.fromJson(groupJson(_g1, name: 'ثالثة ثانوي')),
          pending: false,
        ),
        GroupEntry(
          GroupRow.fromJson(groupJson(_g2, name: 'أولى ثانوي')),
          pending: false,
        ),
      ]);
      await tester.pumpWidget(
        app(
          RollCallPage(
            attendance: attendance,
            students: _SlowForGroup(roster(), _g2, gate.future),
            groups: two,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('أحمد'), findsOneWidget);
      await tester.tap(find.byKey(const Key('group:$_g2')));
      await tester.pump();
      // The new group's data has not arrived: nothing of the old group shows.
      expect(find.text('أحمد'), findsNothing);
      expect(find.byKey(const Key('restPresent')), findsNothing);
      gate.complete();
      await tester.pumpAndSettle();
    });

    testWidgets('today is recomputed before each mark, not captured at open', (
      tester,
    ) async {
      await open(tester);
      attendance.todayValue = '2026-12-05';
      await tester.tap(find.byKey(const Key('mark:$_s1:present')));
      await tester.pumpAndSettle();
      expect(attendance.marked.single.$3, '2026-12-05');
      expect(find.byKey(const Key('date:2026-12-05')), findsOneWidget);
    });

    testWidgets('a past midnight makes the old tomorrow+1 refusal move too', (
      tester,
    ) async {
      await open(tester, initialDate: '2026-12-06');
      attendance.todayValue = '2026-12-05';
      await tester.tap(find.byKey(const Key('mark:$_s1:present')));
      await tester.pumpAndSettle();
      expect(attendance.marked.single.$3, '2026-12-06');
    });

    testWidgets('a viewer sees the marks but has no buttons (fails closed)', (
      tester,
    ) async {
      await open(
        tester,
        role: 'assistant',
        perms: const ['view_attendance', 'view_students', 'view_groups'],
        marks: [attendanceEntry(_s1, _g1, _today, AttendanceStatus.present)],
      );
      expect(find.text('أحمد'), findsOneWidget);
      expect(find.byKey(const Key('mark:$_s1:present')), findsNothing);
      expect(find.byKey(const Key('restPresent')), findsNothing);
      expect(find.byKey(const Key('openScan')), findsNothing);
    });

    testWidgets('without view_attendance the page shows nothing', (
      tester,
    ) async {
      await open(tester, role: 'cashier', perms: const ['collect_payments']);
      expect(find.text('أحمد'), findsNothing);
    });
  });

  group('student attendance tab', () {
    StudentTabContext ctx(FakeAttendanceAccess a) => StudentTabContext(
      student: StudentRow.fromJson(studentJson(_s1, groupId: _g1)),
      students: roster(),
      attendance: a,
    );

    testWidgets('shows the history with counts and marks today', (
      tester,
    ) async {
      tallScreen(tester);
      final a = FakeAttendanceAccess(
        initial: [
          attendanceEntry(_s1, _g1, '2026-12-01', AttendanceStatus.present),
          attendanceEntry(_s1, _g1, '2026-12-02', AttendanceStatus.absent),
        ],
      );
      await tester.pumpWidget(
        app(Builder(builder: (c) => attendanceTab.builder(c, ctx(a)))),
      );
      await tester.pumpAndSettle();
      expect(find.text('الأربعاء 2 ديسمبر'), findsOneWidget);
      expect(find.byKey(const Key('count:absent')), findsOneWidget);
      await tester.tap(find.byKey(const Key('today:late')));
      await tester.pumpAndSettle();
      expect(a.marked, [(_s1, _g1, _today, AttendanceStatus.late)]);
    });

    testWidgets('the host drops the tab without view_attendance', (
      tester,
    ) async {
      await tester.pumpWidget(
        app(
          StudentDetailPage(
            students: roster(),
            studentId: _s1,
            tabs: kStudentTabs,
            attendance: FakeAttendanceAccess(),
          ),
          role: 'assistant',
          perms: const ['view_students'],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('الحضور'), findsNothing);
    });

    testWidgets('the host shows the tab to a viewer', (tester) async {
      await tester.pumpWidget(
        app(
          StudentDetailPage(
            students: roster(),
            studentId: _s1,
            tabs: kStudentTabs,
            attendance: FakeAttendanceAccess(),
          ),
          role: 'assistant',
          perms: const ['view_students', 'view_attendance'],
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(MdSectionTabs),
          matching: find.text('الحضور'),
        ),
        findsOneWidget,
      );
    });
  });

  group('under the real router', () {
    testWidgets('the roll-call page opens the scan page and Back returns', (
      tester,
    ) async {
      final auth = FakeAuthCubit(readyAs('owner'));
      final router = buildRouter(auth: auth);
      final scanner = FakeQrScanner();
      final sync = FakeSyncAccess()
        ..students = roster()
        ..groups = groups()
        ..attendance = FakeAttendanceAccess();
      await tester.pumpWidget(
        TeacherApp(
          router: router,
          auth: auth,
          sync: sync,
          scannerFactory: () => scanner,
        ),
      );
      await tester.pumpAndSettle();
      router.go('/more/attendance');
      await tester.pumpAndSettle();
      expect(find.byType(RollCallPage), findsOneWidget);
      await tester.tap(find.byKey(const Key('openScan')));
      await tester.pumpAndSettle();
      expect(find.byType(ScanPage), findsOneWidget);
      scanner.scan('ABCD2345');
      await tester.pumpAndSettle();
      expect((sync.attendance! as FakeAttendanceAccess).marked, hasLength(1));
      router.pop();
      await tester.pumpAndSettle();
      expect(find.byType(RollCallPage), findsOneWidget);
    });
  });
}

/// Students of [slowGroup] arrive only when [gate] completes.
class _SlowForGroup extends FakeStudentsAccess {
  _SlowForGroup(FakeStudentsAccess base, this.slowGroup, this.gate)
    : super(base.entries);

  final String slowGroup;
  final Future<void> gate;

  @override
  Stream<List<StudentEntry>> watch({
    String? groupId,
    String query = '',
    StudentStatus? status,
  }) async* {
    if (groupId == slowGroup) await gate;
    yield* super.watch(groupId: groupId, query: query, status: status);
  }
}
