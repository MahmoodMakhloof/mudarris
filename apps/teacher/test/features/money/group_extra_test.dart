import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/app/app.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/data/repos/groups_repository.dart';
import 'package:mudarris_teacher/data/repos/money_repository.dart';
import 'package:mudarris_teacher/data/repos/students_repository.dart';
import 'package:mudarris_teacher/features/auth/auth_cubit.dart';
import 'package:mudarris_teacher/features/money/group_extra_page.dart';
import 'package:mudarris_teacher/features/money/invoices_page.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_groups.dart';
import '../../support/fake_money.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_students.dart';
import '../../support/fake_sync.dart';
import '../../support/pump_app.dart';

const _g1 = '00000000-0000-4000-8000-0000000000c1';
const _g2 = '00000000-0000-4000-8000-0000000000c2';
String _s(int n) => '00000000-0000-4000-8000-0000000000a$n';

void main() {
  late FakeMoneyAccess money;
  late FakeGroupsAccess groups;
  late FakeStudentsAccess students;
  final launched = <Uri>[];
  var done = 0;

  InvoiceView cancelledByHand(int n) {
    final v = invoiceView(_s(n), '2026-12');
    return InvoiceView(
      row: InvoiceRow.fromJson({
        ...v.row.raw,
        'status': 'cancelled',
        'cancelReason': 'manual',
      }),
      pendingCollected: Money.zero,
      displayCollected: Money.zero,
      displayRemaining: Money.zero,
      overdue: false,
    );
  }

  setUp(() {
    launched.clear();
    done = 0;
    groups = FakeGroupsAccess([
      for (final (id, name) in [(_g1, 'السبت'), (_g2, 'الأحد')])
        GroupEntry(
          GroupRow.fromJson(groupJson(id, name: name)),
          pending: false,
        ),
    ]);
    StudentEntry student(int n, String name, String group) => StudentEntry(
      StudentRow.fromJson(studentJson(_s(n), name: name, groupId: group)),
      pending: false,
    );
    students = FakeStudentsAccess([
      student(1, 'أحمد', _g1),
      student(2, 'منى', _g1),
      student(3, 'يوسف', _g1),
      student(4, 'سلمى', _g1),
      student(5, 'عمر', _g2),
    ]);
    money = FakeMoneyAccess(
      initial: [
        invoiceView(_s(1), '2026-12'),
        invoiceView(
          _s(3),
          '2026-12',
          net: '360.00',
          extras: [extra('x9', 'ملزمة', '60.00')],
        ),
        cancelledByHand(4),
      ],
    );
  });

  Future<void> pump(
    WidgetTester tester, {
    String? groupId = _g1,
    AuthState? as,
  }) async {
    tallScreen(tester);
    await tester.pumpWidget(
      wrapApp(
        FakeAuthCubit(as ?? readyAs('owner')),
        GroupExtraPage(
          money: money,
          groups: groups,
          students: students,
          profile: FakeProfileAccess(profileJson(name: 'أحمد حسن')),
          groupId: groupId,
          onDone: () => done++,
          launch: (uri) async {
            launched.add(uri);
            return true;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String key, String text) async {
    await tester.enterText(find.byKey(Key(key)), text);
    await tester.pumpAndSettle();
  }

  bool? ticked(WidgetTester tester, int n) => tester
      .widget<Checkbox>(
        find.descendant(
          of: find.byKey(Key('extra:${_s(n)}')),
          matching: find.byType(Checkbox),
        ),
      )
      .value;

  String? sum(WidgetTester tester) => find
      .byKey(const Key('extraSum'))
      .evaluate()
      .map((e) => (e.widget as Text).data)
      .firstOrNull;

  testWidgets('goes on everybody but who has it, who is cancelled, and who did '
      'not take it', (tester) async {
    await pump(tester);
    expect(find.text('على شهر ديسمبر 2026'), findsOneWidget);
    // Nothing is offered before there is something to add.
    await tap(tester, 'saveExtra');
    expect(money.extrasAdded, isEmpty);

    await tap(tester, 'usual:كتاب');
    await type(tester, 'extraAmount', '١٠٠');
    expect(sum(tester), '100 ج.م على 3 طلاب، المجموع 300 ج.م');
    // The booklet is on one of them already, the invoice of another is cancelled.
    await tap(tester, 'recent:ملزمة');
    expect(
      [for (var n = 1; n < 5; n++) ticked(tester, n)],
      [true, true, false, false],
    );
    expect(find.text('اتضاف عليه 60 ج.م قبل كده'), findsOneWidget);
    expect(find.text('فاتورة الشهر ده ملغية'), findsOneWidget);
    expect(sum(tester), '60 ج.م على طالبين، المجموع 120 ج.م');

    await tap(tester, 'extra:${_s(2)}');
    await tap(tester, 'extra:${_s(4)}');
    expect(sum(tester), '60 ج.م على طالب، المجموع 60 ج.م');
    await tap(tester, 'saveExtra');
    final x = money.extrasAdded.single;
    expect(
      (x.students.single, x.month, x.title, x.amount),
      (_s(1), '2026-12', 'ملزمة', '60.00'),
    );
    expect(find.text('اتضاف على طالب'), findsOneWidget);
  });

  testWidgets('all or nobody in one tap, and another month starts over', (
    tester,
  ) async {
    await pump(tester);
    await type(tester, 'extraTitle', 'مراجعة نهائية');
    await type(tester, 'extraAmount', '50');
    expect(sum(tester), startsWith('50 ج.م على 3 طلاب'));
    await tap(tester, 'extraAll');
    expect(sum(tester), isNull);
    await tap(tester, 'extraAll');
    expect(ticked(tester, 4), isFalse, reason: 'cancelled stays out');
    await tap(tester, 'extraNextMonth');
    expect(find.text('على شهر يناير 2027'), findsOneWidget);
    // Nobody is cancelled there.
    expect(sum(tester), startsWith('50 ج.م على 4 طلاب'));
    await tap(tester, 'saveExtra');
    expect(money.extrasAdded.single.month, '2027-01');
    expect(money.extrasAdded.single.students, hasLength(4));
  });

  testWidgets('then: tell the chat, the next group, or take it back', (
    tester,
  ) async {
    await pump(tester);
    await type(tester, 'extraTitle', 'ملزمة الباب التاني');
    await type(tester, 'extraAmount', '60');
    await tap(tester, 'saveExtra');
    await tap(tester, 'extraTell');
    expect(
      launched.single.queryParameters['text'],
      'السلام عليكم،\n'
      'اتضاف 60 ج.م على حساب ديسمبر 2026: ملزمة الباب التاني.\n'
      'مستر أحمد حسن',
    );

    await tap(tester, 'extraMore');
    await tap(tester, 'group:$_g2');
    // What was typed is still there for the next group.
    expect(sum(tester), '60 ج.م على طالب، المجموع 60 ج.م');
    await tap(tester, 'saveExtra');
    expect(money.extrasAdded.last.students, [_s(5)]);

    await tap(tester, 'extraTakeBack');
    await tap(tester, 'confirmYes');
    expect(money.extrasRemoved, ['extra:${_s(5)}']);
    expect(find.byKey(const Key('saveExtra')), findsOneWidget);

    await tap(tester, 'saveExtra');
    await tap(tester, 'extraFinish');
    expect(done, 1);
  });

  testWidgets('what the server would refuse is said at the field', (
    tester,
  ) async {
    await pump(tester);
    await type(tester, 'extraTitle', 'كتاب');
    await type(tester, 'extraAmount', '60');
    money.actionError = const CollectInputError('amount', 'المبلغ كبير');
    await tap(tester, 'saveExtra');
    expect(find.text('المبلغ كبير'), findsOneWidget);
    expect(find.byKey(const Key('extraDone')), findsNothing);
  });

  testWidgets('needs edit_invoices, on the page and on the way to it', (
    tester,
  ) async {
    await pump(tester, as: readyAs('assistant', ['view_invoices']));
    expect(find.text('مش متاح ليك'), findsOneWidget);
    expect(authRedirect(readyAs('owner'), '/accounts/extra'), isNull);
    expect(
      authRedirect(readyAs('assistant', ['view_invoices']), '/accounts/extra'),
      '/accounts',
    );
  });

  testWidgets('from the accounts tab and back', (tester) async {
    tallScreen(tester);
    final auth = FakeAuthCubit(readyAs('owner'));
    final router = buildRouter(auth: auth);
    await tester.pumpWidget(
      TeacherApp(
        router: router,
        auth: auth,
        sync: FakeSyncAccess()
          ..students = students
          ..groups = groups
          ..money = money
          ..profile = FakeProfileAccess(profileJson()),
      ),
    );
    await tester.pumpAndSettle();
    router.go('/accounts');
    await tester.pumpAndSettle();
    await tap(tester, 'addExtra');
    expect(find.byType(GroupExtraPage), findsOneWidget);
    await type(tester, 'extraTitle', 'كتاب');
    await type(tester, 'extraAmount', '60');
    await tap(tester, 'saveExtra');
    await tap(tester, 'extraFinish');
    expect(find.byType(GroupExtraPage), findsNothing);
    expect(find.byType(InvoicesPage), findsOneWidget);
    auth.set(readyAs('assistant', ['view_invoices']));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('addExtra')), findsNothing);
  });
}
