import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mudarris_teacher/data/session/session_outbox.dart';
import 'package:mudarris_teacher/features/auth/auth_cubit.dart';
import 'package:mudarris_teacher/features/settings/settings_page.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/pump_app.dart';

class _MockAuth extends MockCubit<AuthState> implements AuthCubit {}

PendingCommand cmd(String id, String type, String payload) =>
    PendingCommand(commandId: id, type: type, payload: payload);

final _entries = [
  cmd('1', 'student.create', '{"name":"x"}'),
  cmd(
    '2',
    'payment.record',
    '{"studentId":"s","month":"2026-11","amount":"150.00"}',
  ),
  cmd('3', 'attendance.mark', '{}'),
  cmd(
    '4',
    'payment.record',
    '{"studentId":"s","month":"2026-11","amount":"75.50"}',
  ),
];

void main() {
  late _MockAuth cubit;

  setUp(() {
    cubit = _MockAuth();
    when(() => cubit.state).thenReturn(readyAs('owner'));
    when(
      () => cubit.logout(force: any(named: 'force')),
    ).thenAnswer((_) async {});
  });

  Future<void> openPage(WidgetTester tester, {List<String>? opened}) async {
    await tester.pumpWidget(
      wrapApp(cubit, SettingsPage(onOpen: (r) => opened?.add(r))),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapLogout(WidgetTester tester) async {
    await tester.tap(find.text('تسجيل الخروج'));
    await tester.pumpAndSettle();
  }

  testWidgets('everybody finds «كلّمنا», an assistant too', (tester) async {
    tallScreen(tester);
    when(() => cubit.state).thenReturn(readyAs('assistant'));
    final launched = <Uri>[];
    await tester.pumpWidget(
      wrapApp(
        cubit,
        SettingsPage(
          onOpen: (_) {},
          launch: (uri) async {
            launched.add(uri);
            return true;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('contactRow')));
    await tester.tap(find.byKey(const Key('privacyRow')));
    expect(launched, [
      Uri.parse('https://mudarris.online/contact'),
      Uri.parse('https://mudarris.online/privacy'),
    ]);
  });

  testWidgets('logout with nothing queued signs out without a dialog', (
    tester,
  ) async {
    tallScreen(tester);
    await openPage(tester);
    await tapLogout(tester);
    verify(() => cubit.logout()).called(1);
    expect(find.byType(Dialog), findsNothing);
  });

  group('forced logout (P3-6, P3-22)', () {
    setUp(() {
      when(() => cubit.logout()).thenThrow(OutboxNotEmpty(4, _entries));
    });

    testWidgets('lists every command, payments first with bold amounts', (
      tester,
    ) async {
      tallScreen(tester);
      await openPage(tester);
      await tapLogout(tester);
      final texts = tester
          .widgetList<Text>(
            find.descendant(
              of: find.byKey(const Key('droppedList')),
              matching: find.byType(Text),
            ),
          )
          .map((t) => t.data ?? '')
          .toList();
      expect(texts.length, 4);
      // Payments first, in send order, amounts shown.
      expect(texts[0], contains('150'));
      expect(texts[1], contains('75.50'));
      expect(texts[0], contains('ج.م'));
      // The others follow with their Arabic label, in send order.
      expect(texts[2], isNot(contains('ج.م')));
      expect(texts[3], isNot(contains('ج.م')));
      final first = tester.widget<Text>(
        find
            .descendant(
              of: find.byKey(const Key('droppedList')),
              matching: find.byType(Text),
            )
            .first,
      );
      expect(first.style?.fontWeight, FontWeight.w800);
      expect(find.textContaining('4'), findsWidgets);
    });

    testWidgets('the confirm button stays disabled until حذف is typed', (
      tester,
    ) async {
      tallScreen(tester);
      await openPage(tester);
      await tapLogout(tester);
      await tester.tap(find.byKey(const Key('forceContinue')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('forceFinal')), findsNothing);
      await tester.enterText(find.byKey(const Key('forceWord')), 'احذف');
      await tester.pump();
      await tester.tap(find.byKey(const Key('forceContinue')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('forceFinal')), findsNothing);
      verifyNever(() => cubit.logout(force: true));
    });

    testWidgets('typing حذف then confirming twice drops and logs out', (
      tester,
    ) async {
      tallScreen(tester);
      await openPage(tester);
      await tapLogout(tester);
      await tester.enterText(find.byKey(const Key('forceWord')), 'حذف');
      await tester.pump();
      await tester.tap(find.byKey(const Key('forceContinue')));
      await tester.pumpAndSettle();
      // The second confirmation: nothing dropped yet.
      verifyNever(() => cubit.logout(force: true));
      await tester.tap(find.byKey(const Key('forceFinal')));
      await tester.pumpAndSettle();
      verify(() => cubit.logout(force: true)).called(1);
    });

    testWidgets('backing out at the second confirmation drops nothing', (
      tester,
    ) async {
      tallScreen(tester);
      await openPage(tester);
      await tapLogout(tester);
      await tester.enterText(find.byKey(const Key('forceWord')), 'حذف');
      await tester.pump();
      await tester.tap(find.byKey(const Key('forceContinue')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('forceBack')));
      await tester.pumpAndSettle();
      verifyNever(() => cubit.logout(force: true));
    });

    testWidgets('cancel at the first dialog drops nothing', (tester) async {
      tallScreen(tester);
      await openPage(tester);
      await tapLogout(tester);
      await tester.tap(find.byKey(const Key('forceCancel')));
      await tester.pumpAndSettle();
      verifyNever(() => cubit.logout(force: true));
    });
  });

  testWidgets('rows open their routes; staff entry is gated', (tester) async {
    tallScreen(tester);
    final opened = <String>[];
    await openPage(tester, opened: opened);
    await tester.tap(find.text('صفحتك'));
    await tester.tap(find.text('اسمك ولقبك'));
    await tester.tap(find.text('قواعد الحساب والفواتير'));
    await tester.tap(find.text('أسباب الإعفاء'));
    await tester.tap(find.text('تقويم الحساب'));
    await tester.tap(find.text('الإشعارات'));
    await tester.tap(find.text('المواد والمراحل'));
    await tester.tap(find.text('سر شبكة الامتحانات'));
    expect(opened, [
      '/more/settings/page',
      '/more/settings/profile',
      '/more/settings/billing',
      '/more/settings/exemptions',
      '/more/settings/calendar',
      '/more/settings/notifications',
      '/more/settings/teaching',
      '/more/settings/lan',
    ]);
    expect(find.text('المساعدين'), findsOneWidget);
  });

  testWidgets('without manage_settings the setting rows are hidden (fail '
      'closed), logout stays', (tester) async {
    tallScreen(tester);
    await tester.pumpWidget(
      wrapApp(
        FakeAuthCubit(readyAs('cashier', const ['collect_payments'])),
        SettingsPage(onOpen: (_) {}),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('تسجيل الخروج'), findsOneWidget);
    expect(find.text('صفحتك'), findsNothing);
    expect(find.text('الفلوس'), findsNothing);
    expect(find.text('المساعدين'), findsNothing);
  });
}
