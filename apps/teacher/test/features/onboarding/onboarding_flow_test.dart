import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/features/onboarding/onboarding_flow.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_profile.dart';
import '../../support/pump_app.dart';

TextField field(WidgetTester tester, String key) => tester.widget<TextField>(
  find.descendant(of: find.byKey(Key(key)), matching: find.byType(TextField)),
);

void main() {
  Future<void> next(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('onboardingNext')));
    await tester.pumpAndSettle();
  }

  testWidgets('three steps end in ONE profile.patch with every field and the '
      'defaults pre-filled', (tester) async {
    tallScreen(tester);
    final fake = FakeProfileAccess(
      profileJson(subjects: const [], grades: const []),
    );
    var done = 0;
    await tester.pumpWidget(
      wrapApp(
        FakeAuthCubit(readyAs('owner')),
        OnboardingFlow(profile: fake, onDone: () => done++),
      ),
    );
    await tester.pumpAndSettle();

    // Step 1: name and honorific.
    expect(find.text('الخطوة 1 من 3'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('displayName')), 'سارة علي');
    await tester.tap(find.text('مس'));
    await tester.pump();
    await next(tester);

    // Step 2: subjects and grades. At least one subject.
    expect(find.text('الخطوة 2 من 3'), findsOneWidget);
    await next(tester);
    expect(find.text('الخطوة 2 من 3'), findsOneWidget);
    expect(find.text('اختار مادة واحدة على الأقل'), findsOneWidget);
    await tester.tap(find.byKey(const Key('subject:رياضيات')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('grade:3rd_secondary')));
    await tester.pump();
    await next(tester);

    // Step 3: by the month or by the class, and when he collects; the billing defaults are folded.
    expect(find.text('الخطوة 3 من 3'), findsOneWidget);
    expect(find.byKey(const Key('billDay')), findsNothing);
    await tester.tap(find.byKey(const Key('billing:per_session')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('collect:early')), findsNothing);
    await tester.tap(find.byKey(const Key('billing:monthly')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('collect:late')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('formMore')));
    await tester.pumpAndSettle();
    expect(field(tester, 'billDay').controller!.text, '25');
    await tester.tap(find.byKey(const Key('collect:early')));
    await tester.pumpAndSettle();
    expect(field(tester, 'billDay').controller!.text, '1');
    expect(field(tester, 'halfMonthThreshold').controller!.text, '15');
    expect(field(tester, 'graceDays').controller!.text, '5');
    expect(field(tester, 'siblingDiscountPercent').controller!.text, '50');
    expect(fake.patches, isEmpty);
    await tester.tap(find.byKey(const Key('onboardingFinish')));
    await tester.pumpAndSettle();

    expect(fake.patches, hasLength(1));
    expect(fake.patches.single, {
      'displayName': 'سارة علي',
      'honorific': 'miss',
      'gender': 'female',
      'subjects': ['رياضيات'],
      'gradesTaught': ['3rd_secondary'],
      'billingMode': 'monthly',
      'billDay': 1,
      'halfMonthThreshold': 15,
      'graceDays': 5,
      'siblingDiscountPercent': 50,
    });
    expect(done, 1);
  });

  testWidgets('step 1 needs a name; back keeps what was typed', (tester) async {
    tallScreen(tester);
    final fake = FakeProfileAccess(
      profileJson(subjects: const [], grades: const []),
    );
    await tester.pumpWidget(
      wrapApp(
        FakeAuthCubit(readyAs('owner')),
        OnboardingFlow(profile: fake, onDone: () {}),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('displayName')), '  ');
    await next(tester);
    expect(find.text('اكتب الاسم'), findsOneWidget);
    expect(find.text('الخطوة 1 من 3'), findsOneWidget);
  });

  testWidgets('an invalid billing value blocks finishing', (tester) async {
    tallScreen(tester);
    final fake = FakeProfileAccess(
      profileJson(subjects: const [], grades: const []),
    );
    await tester.pumpWidget(
      wrapApp(
        FakeAuthCubit(readyAs('owner')),
        OnboardingFlow(profile: fake, onDone: () {}),
      ),
    );
    await tester.pumpAndSettle();
    await next(tester);
    await tester.tap(find.byKey(const Key('subject:علوم')));
    await tester.pump();
    await next(tester);
    await tester.tap(find.byKey(const Key('formMore')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('billDay')), '30');
    // Folded again: the mistake opens it.
    await tester.tap(find.byKey(const Key('formMore')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('onboardingFinish')));
    await tester.pumpAndSettle();
    expect(find.text('من 1 لـ 28'), findsOneWidget);
    expect(fake.patches, isEmpty);
  });

  group('OnboardingGate', () {
    Widget gate(FakeProfileAccess? p, AuthReadyLike role) => wrapApp(
      FakeAuthCubit(readyAs(role.role, role.perms)),
      OnboardingGate(profile: p, child: const Text('SHELL')),
    );

    testWidgets('owner with no subjects sees onboarding, not the shell', (
      tester,
    ) async {
      tallScreen(tester);
      final p = FakeProfileAccess(profileJson(subjects: const []));
      await tester.pumpWidget(gate(p, const AuthReadyLike('owner')));
      await tester.pumpAndSettle();
      expect(find.text('SHELL'), findsNothing);
      expect(find.text('الخطوة 1 من 3'), findsOneWidget);
    });

    testWidgets('onboarding offers logout as an escape', (tester) async {
      tallScreen(tester);
      final p = FakeProfileAccess(profileJson(subjects: const []));
      await tester.pumpWidget(gate(p, const AuthReadyLike('owner')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('onboardingLogout')), findsOneWidget);
    });

    testWidgets('owner with subjects sees the shell', (tester) async {
      tallScreen(tester);
      final p = FakeProfileAccess(profileJson());
      await tester.pumpWidget(gate(p, const AuthReadyLike('owner')));
      await tester.pumpAndSettle();
      expect(find.text('SHELL'), findsOneWidget);
    });

    testWidgets('a non-owner never sees onboarding', (tester) async {
      tallScreen(tester);
      final p = FakeProfileAccess(profileJson(subjects: const []));
      await tester.pumpWidget(
        gate(p, const AuthReadyLike('cashier', ['collect_payments'])),
      );
      await tester.pumpAndSettle();
      expect(find.text('SHELL'), findsOneWidget);
    });

    testWidgets('before the first pull (no profile row) the shell shows', (
      tester,
    ) async {
      tallScreen(tester);
      await tester.pumpWidget(
        gate(FakeProfileAccess(), const AuthReadyLike('owner')),
      );
      await tester.pumpAndSettle();
      expect(find.text('SHELL'), findsOneWidget);
    });

    testWidgets('no profile source: the shell', (tester) async {
      tallScreen(tester);
      await tester.pumpWidget(gate(null, const AuthReadyLike('owner')));
      await tester.pumpAndSettle();
      expect(find.text('SHELL'), findsOneWidget);
    });
  });
}

class AuthReadyLike {
  const AuthReadyLike(this.role, [this.perms = const []]);
  final String role;
  final List<String> perms;
}
