import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/app/app.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/data/repos/follow_up_repository.dart';
import 'package:mudarris_teacher/data/repos/groups_repository.dart';
import 'package:mudarris_teacher/data/repos/students_repository.dart';
import 'package:mudarris_teacher/features/followup/follow_up_page.dart';

import '../../support/fake_attendance.dart';
import '../../support/fake_auth_cubit.dart';
import '../../support/fake_billing.dart';
import '../../support/fake_exams.dart';
import '../../support/fake_follow_up.dart';
import '../../support/fake_groups.dart';
import '../../support/fake_money.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_registrations.dart';
import '../../support/fake_results.dart';
import '../../support/fake_staff.dart';
import '../../support/fake_students.dart';
import '../../support/fake_sync.dart';
import '../../support/fake_templates.dart';
import '../../support/pump_app.dart';

StudentRow _student(String id, String name, {String? parentPhone}) =>
    StudentRow.fromJson(
      studentJson(
        id,
        name: name,
        groupId: fakeGroupId,
        parentPhone: parentPhone,
      ),
    );

void main() {
  late FakeFollowUpAccess followUp;
  late FakeSyncAccess sync;
  late GoRouter router;

  final ahmed = _student(resStudent1, 'أحمد علي', parentPhone: '01012345678');
  final mona = _student(resStudent2, 'منى سعيد');

  setUp(() {
    followUp = FakeFollowUpAccess(
      list: [
        FollowUp(ahmed, absentInRow: 3, homework: (missed: 3, of: 4)),
        FollowUp(mona, money: (months: 2, left: Money.parse('500.00'))),
      ],
    );
  });

  Future<void> pump(
    WidgetTester tester, {
    String location = kFollowUpRoute,
    String role = 'owner',
    List<String> perms = const [],
  }) async {
    tallScreen(tester);
    final auth = FakeAuthCubit(readyAs(role, perms));
    router = buildRouter(auth: auth);
    sync = FakeSyncAccess()
      ..followUp = followUp
      ..attendance = FakeAttendanceAccess()
      ..money = FakeMoneyAccess()
      ..registrations = FakeRegistrationsAccess([])
      ..billingSummary = FakeBillingSummaryAccess(null)
      ..exams = FakeExamsAccess()
      ..groups = FakeGroupsAccess([
        GroupEntry(GroupRow.fromJson(groupJson(fakeGroupId)), pending: false),
      ])
      ..students = FakeStudentsAccess([
        StudentEntry(ahmed, pending: false),
        StudentEntry(mona, pending: false),
      ])
      ..templates = FakeTemplatesAccess()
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

  testWidgets('each student with the reasons, and the reasons as filters', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('أحمد علي'), findsOneWidget);
    expect(find.text('غياب آخر 3 حصص'), findsOneWidget);
    expect(find.text('متأخر شهرين: 500 ج.م'), findsOneWidget);
    expect(find.text('الكل 2'), findsOneWidget);
    // No reason nobody has.
    expect(find.byKey(const Key('concern:marks')), findsNothing);
    await tester.tap(find.byKey(const Key('concern:money')));
    await tester.pumpAndSettle();
    expect(find.text('أحمد علي'), findsNothing);
    expect(find.text('منى سعيد'), findsOneWidget);
  });

  testWidgets('dealt with: gone, and back with one tap', (tester) async {
    await pump(tester);
    await tester.tap(find.byKey(const Key('dealt:$resStudent1')));
    await tester.pumpAndSettle();
    expect(followUp.done, [resStudent1]);
    expect(find.text('أحمد علي'), findsNothing);
    await tester.tap(find.text('رجّعه'));
    await tester.pumpAndSettle();
    expect(find.text('أحمد علي'), findsOneWidget);
  });

  testWidgets('the message is filled with why; calling needs a number', (
    tester,
  ) async {
    await pump(tester);
    expect(find.byKey(const Key('call:$resStudent1')), findsOneWidget);
    expect(find.byKey(const Key('call:$resStudent2')), findsNothing);
    await tester.tap(find.byKey(const Key('message:$resStudent1')));
    await tester.pumpAndSettle();
    expect(find.textContaining('- غياب آخر 3 حصص.'), findsOneWidget);
    expect(find.textContaining('الواجب ناقص في 3 من آخر 4'), findsOneWidget);
  });

  testWidgets('each reason needs its own permission', (tester) async {
    await pump(
      tester,
      role: 'assistant',
      perms: const ['view_students', 'view_attendance'],
    );
    expect(followUp.asked.last, {Concern.absent});
    expect(find.text('منى سعيد'), findsNothing);
    // And writing to families its own too.
    expect(find.byKey(const Key('message:$resStudent1')), findsNothing);
  });

  testWidgets('without view_students the page is not reached', (tester) async {
    await pump(tester, role: 'cashier', perms: const ['collect_payments']);
    expect(find.byType(FollowUpPage), findsNothing);
    expect(followUp.asked, isEmpty);
  });

  testWidgets('nobody: says what would bring somebody here', (tester) async {
    followUp.list = const [];
    await pump(tester);
    expect(find.byKey(const Key('nobodyToFollow')), findsOneWidget);
  });

  testWidgets('a failure offers another try', (tester) async {
    followUp.error = StateError('x');
    await pump(tester);
    followUp.error = null;
    await tester.tap(find.byKey(const Key('retryFollowUp')));
    await tester.pumpAndSettle();
    expect(find.text('أحمد علي'), findsOneWidget);
  });

  testWidgets('the home page counts them, leads here, and follows', (
    tester,
  ) async {
    await pump(tester, location: '/home');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    final tile = find.byKey(const Key('tile:followUps'));
    expect(find.descendant(of: tile, matching: find.text('2')), findsOneWidget);
    await tester.ensureVisible(tile);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(find.byType(FollowUpPage), findsOneWidget);
    await tester.tap(find.byKey(const Key('dealt:$resStudent2')));
    await tester.pumpAndSettle();
    router.pop();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.descendant(of: tile, matching: find.text('1')), findsOneWidget);
  });
}
