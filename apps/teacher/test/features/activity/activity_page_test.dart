import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/features/activity/activity_page.dart';
import 'package:mudarris_teacher/features/activity/activity_routes.dart';

import '../../support/activity_log.dart';
import '../../support/fake_auth_cubit.dart';
import '../../support/fake_staff.dart';
import '../../support/pump_app.dart';

void main() {
  late FakeStaffAccess staff;
  late List<String> opened;

  setUp(() {
    staff = FakeStaffAccess([
      member('owner', role: 'owner', name: 'أحمد هادي'),
      member(staffUuid1, name: 'منى سعيد'),
      member(staffUuid2, name: 'كريم عادل', role: 'assistant'),
    ])..log = sampleLog();
    opened = [];
  });

  Future<void> pump(
    WidgetTester tester, {
    String? who,
    String role = 'owner',
    List<String> perms = const [],
  }) async {
    tallScreen(tester);
    await tester.pumpWidget(
      wrapApp(
        FakeAuthCubit(readyAs(role, perms)),
        WhoDidWhatPage(
          staff: staff,
          who: who,
          onOpen: opened.add,
          // Saturday evening in Cairo.
          now: () => DateTime.utc(2026, 12, 5, 18),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'by day, each with who did it and when, and a tap opens whom it is about',
    (tester) async {
      await pump(tester);
      expect(find.text('النهارده'), findsOneWidget);
      expect(find.text('امبارح'), findsOneWidget);
      expect(find.text('الأربعاء 2 ديسمبر'), findsOneWidget);
      expect(find.text('رجوع في دفعة: 250 ج.م'), findsOneWidget);
      expect(
        find.text('يوسف سمير، ديسمبر 2026، السبب: المبلغ غلط'),
        findsOneWidget,
      );
      expect(find.text('منى سعيد، 4:40 م'), findsOneWidget);
      await tester.tap(find.text('رجوع في دفعة: 250 ج.م'));
      await tester.tap(find.text('قفل امتحان'));
      await tester.tap(find.text('تغيير سعر مجموعة'));
      // A deleted student has nothing to open.
      await tester.tap(find.text('حذف طالب'));
      expect(opened, [
        '/students/00000000-0000-4000-8000-000000000101',
        '/more/exams/00000000-0000-4000-8000-000000000600',
        '/groups/00000000-0000-4000-8000-000000000001',
      ]);
    },
  );

  testWidgets('one person, and one part of the work', (tester) async {
    await pump(tester);
    await tester.tap(find.byKey(const Key('who:$staffUuid2')));
    await tester.pumpAndSettle();
    expect(find.text('رجوع في دفعة: 250 ج.م'), findsNothing);
    expect(find.text('حذف طالب'), findsOneWidget);
    await tester.tap(find.byKey(const Key('topic:money')));
    await tester.pumpAndSettle();
    expect(find.text('حذف طالب'), findsNothing);
    expect(find.text('تغيير حساب طالب'), findsOneWidget);
    expect(staff.activityAsks.last, (
      before: null,
      actor: staffUuid2,
      topic: 'money',
    ));
    await tester.tap(find.byKey(const Key('who:owner')));
    await tester.tap(find.byKey(const Key('topic:exams')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('noActivity')), findsOneWidget);
    expect(find.text('مفيش حاجة بالاختيار ده'), findsOneWidget);
  });

  testWidgets('opened for one person; the older ones come in pages', (
    tester,
  ) async {
    staff.activityPage = 2;
    await pump(tester, who: staffUuid2);
    expect(find.text('تغيير حساب طالب'), findsOneWidget);
    expect(find.text('قفل امتحان'), findsOneWidget);
    expect(find.text('حذف طالب'), findsNothing);
    await tester.tap(find.byKey(const Key('activityMore')));
    await tester.pumpAndSettle();
    expect(find.text('حذف طالب'), findsOneWidget);
    expect(find.text('تغيير حساب طالب'), findsOneWidget);
    expect(find.byKey(const Key('activityMore')), findsNothing);
  });

  testWidgets('a teacher alone has no filter by person', (tester) async {
    staff.members = [member('owner', role: 'owner', name: 'أحمد هادي')];
    await pump(tester);
    expect(find.text('الكل'), findsNothing);
    expect(find.text('كل حاجة'), findsOneWidget);
  });

  testWidgets('without the net it says so, and tries again', (tester) async {
    staff
      ..activityError = NetworkException('down')
      ..listError = NetworkException('down');
    await pump(tester);
    expect(find.text('مفيش اتصال'), findsOneWidget);
    staff
      ..activityError = null
      ..listError = null;
    await tester.tap(find.byKey(const Key('retry')));
    await tester.pumpAndSettle();
    expect(find.text('رجوع في دفعة: 250 ج.م'), findsOneWidget);
  });

  testWidgets('needs manage_employees: nothing is asked for without it', (
    tester,
  ) async {
    await pump(tester, role: 'cashier', perms: const ['view_payments']);
    expect(staff.activityAsks, isEmpty);
    expect(staff.lists, 0);
  });

  test('the route is held to manage_employees', () {
    expect(authRedirect(readyAs('owner'), kActivityRoute), isNull);
    expect(
      authRedirect(readyAs('cashier', const ['view_payments']), kActivityRoute),
      '/more',
    );
  });
}
