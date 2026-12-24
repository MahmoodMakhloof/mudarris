import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';
import 'package:mudarris_teacher/data/repos/groups_repository.dart';
import 'package:mudarris_teacher/features/home/home_page.dart';

import '../../support/fake_attendance.dart';
import '../../support/fake_auth_cubit.dart';
import '../../support/fake_classes.dart';
import '../../support/fake_groups.dart';
import '../../support/fake_money.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_registrations.dart';
import '../../support/pump_app.dart';

const _g1 = '00000000-0000-4000-8000-000000000001';
const _s1 = '00000000-0000-4000-8000-0000000000a1';
const _r1 = '00000000-0000-4000-8000-0000000000c1';

void main() {
  late FakeGroupsAccess groups;
  late FakeMoneyAccess money;
  late FakeRegistrationsAccess registrations;
  final opened = <String>[];
  late FakeAuthCubit auth;

  Future<void> pump(
    WidgetTester tester,
    String role,
    List<String> perms, {
    FakeClassesAccess? classes,
    FakeAttendanceAccess? attendance,
    DateTime? now,
  }) async {
    tallScreen(tester);
    opened.clear();
    groups = FakeGroupsAccess([
      GroupEntry(
        GroupRow.fromJson(groupJson(_g1, name: 'ثالثة ثانوي')),
        pending: false,
      ),
    ]);
    money = FakeMoneyAccess(
      initial: [invoiceView(_s1, '2026-12', collected: '120.00')],
    )..conflicts = [conflictRow(_s1)];
    registrations = FakeRegistrationsAccess([registrationRow(_r1)]);
    auth = FakeAuthCubit(readyAs(role, perms));
    await tester.pumpWidget(
      wrapApp(
        auth,
        HomePage(
          groups: groups,
          money: money,
          attendance: attendance ?? FakeAttendanceAccess(),
          registrations: registrations,
          profile: FakeProfileAccess(profileJson()),
          classes: classes,
          // Saturday 2026-12-05 in Cairo.
          now: () => now ?? DateTime.utc(2026, 12, 4, 23, 30),
          onOpen: opened.add,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('owner sees the month total, every tile and the groups', (
    tester,
  ) async {
    await pump(tester, 'owner', const []);
    expect(find.byKey(const Key('hero:collected')), findsOneWidget);
    expect(find.text('120 ج.م'), findsOneWidget);
    for (final k in ['unpaid', 'conflicts', 'registrations', 'attendance']) {
      expect(find.byKey(Key('tile:$k')), findsOneWidget, reason: k);
    }
    expect(find.byKey(const Key('group:$_g1')), findsOneWidget);
    expect(find.text('5:00'), findsOneWidget);
    expect(find.text('العصر'), findsOneWidget);
  });

  testWidgets('the band: where the group stopped, and cancelling the class', (
    tester,
  ) async {
    final classes = FakeClassesAccess(
      todayValue: '2026-12-05',
      initial: [
        classDay(_g1, '2026-11-28', topic: 'الدوال', homework: 'ص 40\nوص 41'),
      ],
    );
    await pump(tester, 'owner', const [], classes: classes);
    expect(find.text('وقفنا عند: الدوال'), findsOneWidget);
    expect(find.text('الواجب: ص 40'), findsOneWidget);
    await tester.tap(find.byKey(const Key('planNext')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('plan:cancelled')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('savePlan')));
    await tester.pumpAndSettle();
    expect(classes.planned.single.$2.date, '2026-12-05');
    expect(find.byKey(const Key('noClassLeft')), findsOneWidget);
    expect(opened, isEmpty);
  });

  testWidgets('marked and on: the band asks what it is about', (tester) async {
    final classes = FakeClassesAccess(todayValue: '2026-12-05');
    final marked = FakeAttendanceAccess(
      initial: [
        attendanceEntry(_s1, _g1, '2026-12-05', AttendanceStatus.present),
      ],
    );
    // Half past five in Cairo, in the class.
    final now = DateTime.utc(2026, 12, 5, 15, 30);
    await pump(
      tester,
      'owner',
      const [],
      classes: classes,
      attendance: marked,
      now: now,
    );
    // Held already: too late to cancel it.
    expect(find.byKey(const Key('planNext')), findsNothing);
    await tester.tap(find.byKey(const Key('writeNext')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('logTopic')),
        matching: find.byType(TextField),
      ),
      'النهايات',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('saveLog')));
    await tester.pumpAndSettle();
    expect(classes.logged.single.$3, 'النهايات');
    expect(find.byKey(const Key('writeNext')), findsNothing);
    expect(find.text('تعديل الحضور'), findsOneWidget);
    // An assistant who only marks is not asked.
    await tester.pumpWidget(const SizedBox());
    await pump(
      tester,
      'assistant',
      const ['view_groups', 'view_attendance', 'mark_attendance'],
      classes: FakeClassesAccess(todayValue: '2026-12-05'),
      attendance: marked,
      now: now,
    );
    expect(find.byKey(const Key('writeNext')), findsNothing);
    expect(find.byKey(const Key('planNext')), findsNothing);
    expect(find.text('تعديل الحضور'), findsOneWidget);
  });

  testWidgets('each tile opens its feature screen', (tester) async {
    await pump(tester, 'owner', const []);
    await tester.tap(find.byKey(const Key('hero:collected')));
    await tester.tap(find.byKey(const Key('tile:unpaid')));
    await tester.tap(find.byKey(const Key('tile:conflicts')));
    await tester.tap(find.byKey(const Key('tile:registrations')));
    await tester.tap(find.byKey(const Key('tile:attendance')));
    await tester.tap(find.byKey(const Key('group:$_g1')));
    expect(opened, [
      '/accounts',
      '/more/unpaid',
      '/more/unpaid/conflicts',
      '/more/registrations',
      '/more/attendance',
      '/more/attendance?group=$_g1',
    ]);
  });

  testWidgets('a restricted user sees only what the permissions allow', (
    tester,
  ) async {
    await pump(tester, 'assistant', const ['view_groups', 'view_invoices']);
    // No view_payments: no money total, no conflicts tile.
    expect(find.byKey(const Key('hero:collected')), findsNothing);
    expect(find.byKey(const Key('tile:conflicts')), findsNothing);
    expect(find.textContaining('ج.م'), findsNothing);
    // No view_students / view_attendance: those tiles are gone too.
    expect(find.byKey(const Key('tile:registrations')), findsNothing);
    expect(find.byKey(const Key('tile:attendance')), findsNothing);
    // Still allowed: unpaid tile and the groups list.
    expect(find.byKey(const Key('tile:unpaid')), findsOneWidget);
    expect(find.byKey(const Key('group:$_g1')), findsOneWidget);
    // Without view_attendance a group opens the groups tab.
    await tester.tap(find.byKey(const Key('group:$_g1')));
    expect(opened, ['/groups']);
  });

  testWidgets('a user with no permissions sees no tiles at all', (
    tester,
  ) async {
    await pump(tester, 'assistant', const []);
    expect(find.byKey(const Key('hero:collected')), findsNothing);
    expect(find.byKey(const Key('noClassLeft')), findsNothing);
    expect(find.byKey(const Key('group:$_g1')), findsNothing);
    expect(find.byType(MdListRow), findsNothing);
    expect(find.byType(MdStatCard), findsNothing);
    expect(find.byType(MdEmptyState), findsNothing);
  });

  testWidgets('a failed feed shows an error with retry, not "…" forever', (
    tester,
  ) async {
    tallScreen(tester);
    final money = FakeMoneyAccess(initial: [])..conflictsError = true;
    await tester.pumpWidget(
      wrapApp(
        FakeAuthCubit(readyAs('owner', const [])),
        HomePage(
          groups: FakeGroupsAccess([]),
          money: money,
          attendance: FakeAttendanceAccess(),
          registrations: FakeRegistrationsAccess([]),
          profile: FakeProfileAccess(profileJson()),
          now: () => DateTime.utc(2026, 12, 4, 23, 30),
          onOpen: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('homeLoadError')), findsOneWidget);
    expect(find.text('…'), findsNothing);
    money.conflictsError = false;
    await tester.tap(find.byKey(const Key('retryHome')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('homeLoadError')), findsNothing);
  });

  testWidgets('updates live when a feed syncs', (tester) async {
    await pump(tester, 'owner', const []);
    expect(find.text('120 ج.م'), findsOneWidget);
    money.views = [invoiceView(_s1, '2026-12', collected: '420.00')];
    money.notify();
    await tester.pumpAndSettle();
    expect(find.text('420 ج.م'), findsOneWidget);
  });

  testWidgets('equal claims do not rebuild the cubit (no spinner flash)', (
    tester,
  ) async {
    await pump(tester, 'owner', const []);
    auth.set(readyAs('owner', const []));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byKey(const Key('hero:collected')), findsOneWidget);
  });

  testWidgets('changed permissions rebuild the figures', (tester) async {
    await pump(tester, 'owner', const []);
    auth.set(readyAs('assistant', const ['view_groups']));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('hero:collected')), findsNothing);
    expect(find.byKey(const Key('group:$_g1')), findsOneWidget);
  });

  testWidgets('unpaid is not called overdue unless it truly is', (
    tester,
  ) async {
    await pump(tester, 'owner', const []);
    expect(find.text('فواتير لسه ماتدفعتش'), findsOneWidget);
    expect(find.textContaining('متأخرة'), findsNothing);
    money.views = [invoiceView(_s1, '2026-11', overdue: true)];
    money.notify();
    await tester.pumpAndSettle();
    expect(find.textContaining('1 متأخرة'), findsOneWidget);
  });

  testWidgets('a day without classes says so', (tester) async {
    await pump(tester, 'owner', const []);
    expect(find.byKey(const Key('noClassLeft')), findsNothing);
    groups.entries = [];
    groups.notify();
    await tester.pumpAndSettle();
    expect(find.text('مفيش حصص النهارده'), findsOneWidget);
  });

  testWidgets('the next class is a band in its colour, with its hour', (
    tester,
  ) async {
    await pump(tester, 'owner', const []);
    expect(find.text('الحصة الجاية'), findsOneWidget);
    expect(find.text('تسجيل الحضور'), findsOneWidget);
    final hue = groupAccent(groups.entries.first.group.color, _g1).color;
    expect(
      find.byWidgetPredicate((w) => w is MdBand && w.color == hue),
      findsOneWidget,
    );
  });

  testWidgets('the month splits into paid, part paid and unpaid', (
    tester,
  ) async {
    await pump(tester, 'owner', const []);
    expect(find.text('مسدد جزئيًا (1)'), findsOneWidget);
    expect(find.text('غير مسدد (0)'), findsOneWidget);
  });

  testWidgets('a payment landing says how much came in', (tester) async {
    await pump(tester, 'owner', const []);
    money.views = [invoiceView(_s1, '2026-12', collected: '200.00')];
    money.notify();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('+80'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('+80'), findsNothing);
  });

  testWidgets('shortcuts follow the permissions', (tester) async {
    await pump(tester, 'owner', const []);
    await tester.tap(find.byKey(const Key('quick:/more/attendance/scan')));
    expect(opened.last, '/more/attendance/scan');
    await pump(tester, 'assistant', const ['view_exams']);
    expect(find.byKey(const Key('quick:/more/exams')), findsOneWidget);
    expect(find.byKey(const Key('quick:/more/attendance/scan')), findsNothing);
  });

  test('startsInLabel uses the Arabic plural', () {
    expect(startsInLabel(-5), 'شغّالة دلوقتي');
    expect(startsInLabel(5), 'بعد 5 دقايق');
    expect(startsInLabel(20), 'بعد 20 دقيقة');
    expect(startsInLabel(60), 'بعد ساعة');
    expect(startsInLabel(118), 'بعد ساعتين');
    expect(startsInLabel(300), 'بعد 5 ساعات');
  });
}
