import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/features/settings/billing_rules_page.dart';
import 'package:mudarris_teacher/features/settings/exemption_reasons_page.dart';
import 'package:mudarris_teacher/features/settings/links_page.dart';
import 'package:mudarris_teacher/features/settings/notifications_settings_page.dart';
import 'package:mudarris_teacher/features/settings/profile_settings_page.dart';
import 'package:mudarris_teacher/features/settings/teaching_settings_page.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_profile.dart';
import '../../support/pump_app.dart';

Widget app(Widget page) => wrapApp(FakeAuthCubit(readyAs('owner')), page);

void main() {
  group('profile page', () {
    testWidgets('choosing miss sends honorific miss and gender female', (
      tester,
    ) async {
    tallScreen(tester);
      final fake = FakeProfileAccess(profileJson());
      await tester.pumpWidget(app(ProfileSettingsPage(profile: fake)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('مس'));
      await tester.pump();
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      expect(fake.patches, [
        {'honorific': 'miss', 'gender': 'female'},
      ]);
    });

    testWidgets('a blank name is refused and nothing is enqueued', (
      tester,
    ) async {
    tallScreen(tester);
      final fake = FakeProfileAccess(profileJson());
      await tester.pumpWidget(app(ProfileSettingsPage(profile: fake)));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, '   ');
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      expect(find.text('اكتب الاسم'), findsOneWidget);
      expect(fake.patches, isEmpty);
    });

    testWidgets('a bad phone is refused; an Arabic-digit phone is accepted', (
      tester,
    ) async {
    tallScreen(tester);
      final fake = FakeProfileAccess(profileJson());
      await tester.pumpWidget(app(ProfileSettingsPage(profile: fake)));
      await tester.pumpAndSettle();
      final phone = find.byKey(const Key('contactPhone'));
      await tester.enterText(phone, '123');
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      expect(find.text('رقم موبايل مصري غير صالح'), findsOneWidget);
      expect(fake.patches, isEmpty);
      await tester.enterText(phone, '٠١٠١٢٣٤٥٦٧٨');
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      expect(fake.patches.single, {'contactPhone': '01012345678'});
    });
  });

  group('teaching page', () {
    testWidgets('adds a subject chip and a grade, saves both', (tester) async {
    tallScreen(tester);
      final fake = FakeProfileAccess(profileJson());
      await tester.pumpWidget(app(TeachingSettingsPage(profile: fake)));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('subjectInput')), 'فيزياء');
      await tester.tap(find.byKey(const Key('addSubject')));
      await tester.pump();
      await tester.tap(find.text('الصف الثاني الثانوي'));
      await tester.pump();
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      expect(fake.patches.single, {
        'subjects': ['math', 'فيزياء'],
        'gradesTaught': ['1st_secondary', '2nd_secondary'],
      });
    });

    testWidgets('refuses a 31st subject', (tester) async {
    tallScreen(tester);
      final fake = FakeProfileAccess(
        profileJson(subjects: [for (var i = 0; i < 30; i++) 's$i']),
      );
      await tester.pumpWidget(app(TeachingSettingsPage(profile: fake)));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('subjectInput')), 'زيادة');
      await tester.tap(find.byKey(const Key('addSubject')));
      await tester.pump();
      expect(find.text('الحد الأقصى 30 مادة'), findsOneWidget);
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      expect(fake.patches, isEmpty);
    });
  });

  group('teaching page validation', () {
    testWidgets('removing every subject is refused', (tester) async {
      tallScreen(tester);
      final fake = FakeProfileAccess(profileJson());
      await tester.pumpWidget(app(TeachingSettingsPage(profile: fake)));
      await tester.pumpAndSettle();
      tester.widget<InputChip>(find.byType(InputChip).first).onDeleted!();
      await tester.pump();
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      expect(find.text('أضف مادة واحدة على الأقل'), findsOneWidget);
      expect(fake.patches, isEmpty);
    });

    testWidgets('a failing patch shows an Arabic message', (tester) async {
      tallScreen(tester);
      final fake = FakeProfileAccess(profileJson())..patchError = StateError('x');
      await tester.pumpWidget(app(TeachingSettingsPage(profile: fake)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('الصف الثاني الثانوي'));
      await tester.pump();
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      expect(find.text('تعذّر الحفظ. راجع البيانات وحاول مرة أخرى.'), findsOneWidget);
    });
  });

  group('billing page', () {
    testWidgets('a sibling discount of ١٢٫٥ sends the number 12.5', (
      tester,
    ) async {
    tallScreen(tester);
      final fake = FakeProfileAccess(profileJson());
      await tester.pumpWidget(app(BillingRulesPage(profile: fake)));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('siblingDiscountPercent')), '١٢٫٥');
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      final v = fake.patches.single['siblingDiscountPercent'];
      expect(v, isA<num>());
      expect(v, 12.5);
      expect(fake.patches.single.length, 1);
    });

    testWidgets('three decimals and out-of-range days are refused', (
      tester,
    ) async {
    tallScreen(tester);
      final fake = FakeProfileAccess(profileJson());
      await tester.pumpWidget(app(BillingRulesPage(profile: fake)));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('siblingDiscountPercent')), '12.555');
      await tester.enterText(find.byKey(const Key('billDay')), '29');
      await tester.enterText(find.byKey(const Key('graceDays')), '28');
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      expect(fake.patches, isEmpty);
      expect(find.text('من 0 إلى 100 وبحد أقصى رقمين بعد العلامة'), findsOneWidget);
      expect(find.text('من 1 إلى 28'), findsOneWidget);
      expect(find.text('من 0 إلى 27'), findsOneWidget);
    });

    testWidgets('switching to per-session sends billingMode per_session', (
      tester,
    ) async {
    tallScreen(tester);
      final fake = FakeProfileAccess(profileJson());
      await tester.pumpWidget(app(BillingRulesPage(profile: fake)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('بالحصة'));
      await tester.pump();
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      expect(fake.patches.single, {'billingMode': 'per_session'});
    });
  });

  group('exemption reasons', () {
    testWidgets('an Arabic label gets key reason_<n>', (tester) async {
    tallScreen(tester);
      final fake = FakeProfileAccess(
        profileJson(reasons: [
          {'key': 'reason_1', 'label': 'يتيم'},
        ]),
      );
      await tester.pumpWidget(app(ExemptionReasonsPage(profile: fake)));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('reasonInput')), 'أخ لمعلم');
      await tester.tap(find.byKey(const Key('addReason')));
      await tester.pump();
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      expect(fake.patches.single, {
        'exemptionReasons': [
          {'key': 'reason_1', 'label': 'يتيم'},
          {'key': 'reason_2', 'label': 'أخ لمعلم'},
        ],
      });
    });
  });

  group('notifications page', () {
    testWidgets('quiet hours with only a start show the message and enqueue '
        'nothing', (tester) async {
    tallScreen(tester);
      final fake = FakeProfileAccess(profileJson());
      await tester.pumpWidget(app(NotificationsSettingsPage(profile: fake)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('quietStart')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('22:00').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      expect(find.text('اختر بداية ونهاية مختلفتين'), findsOneWidget);
      expect(fake.patches, isEmpty);
    });

    testWidgets('equal start and end are refused too', (tester) async {
    tallScreen(tester);
      final fake = FakeProfileAccess(
        profileJson(quietStart: 22, quietEnd: 22),
      );
      await tester.pumpWidget(app(NotificationsSettingsPage(profile: fake)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      expect(find.text('اختر بداية ونهاية مختلفتين'), findsOneWidget);
      expect(fake.patches, isEmpty);
    });

    testWidgets('a valid pair is sent together', (tester) async {
    tallScreen(tester);
      final fake = FakeProfileAccess(profileJson());
      await tester.pumpWidget(app(NotificationsSettingsPage(profile: fake)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('quietStart')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('22:00').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('quietEnd')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('07:00').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      expect(fake.patches.single, {'quietHoursStart': 22, 'quietHoursEnd': 7});
    });
  });

  group('links and slug', () {
    testWidgets('slug_taken shows الرابط ده مستخدم', (tester) async {
    tallScreen(tester);
      final fake = FakeProfileAccess(profileJson())
        ..slugError = const ApiException(
          status: 409,
          code: 'slug_taken',
          message: 'x',
        );
      await tester.pumpWidget(app(LinksPage(profile: fake)));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('slugInput')), 'Sami-Math');
      await tester.tap(find.byKey(const Key('saveSlug')));
      await tester.pumpAndSettle();
      // Confirm dialog mentions the 90-day redirect.
      expect(find.textContaining('90 يوم'), findsOneWidget);
      await tester.tap(find.text('تأكيد التغيير'));
      await tester.pumpAndSettle();
      expect(fake.slugs, ['sami-math']);
      expect(find.text('الرابط ده مستخدم'), findsOneWidget);
    });

    testWidgets('a reserved slug shows الرابط ده محجوز أو غير صالح', (
      tester,
    ) async {
    tallScreen(tester);
      final fake = FakeProfileAccess(profileJson())
        ..slugError = const ApiException(
          status: 400,
          code: 'validation_failed',
          message: 'x',
        );
      await tester.pumpWidget(app(LinksPage(profile: fake)));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('slugInput')), 'admin');
      await tester.tap(find.byKey(const Key('saveSlug')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('تأكيد التغيير'));
      await tester.pumpAndSettle();
      expect(find.text('الرابط ده محجوز أو غير صالح'), findsOneWidget);
    });

    testWidgets('offline slug change says it needs internet', (tester) async {
    tallScreen(tester);
      final fake = FakeProfileAccess(profileJson())
        ..slugError = NetworkException('down');
      await tester.pumpWidget(app(LinksPage(profile: fake)));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('slugInput')), 'sami-math');
      await tester.tap(find.byKey(const Key('saveSlug')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('تأكيد التغيير'));
      await tester.pumpAndSettle();
      expect(find.text('تغيير الرابط يحتاج اتصال بالإنترنت'), findsOneWidget);
    });

    testWidgets('a bad slug is refused before any request', (tester) async {
    tallScreen(tester);
      final fake = FakeProfileAccess(profileJson());
      await tester.pumpWidget(app(LinksPage(profile: fake)));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('slugInput')), '-ab');
      await tester.tap(find.byKey(const Key('saveSlug')));
      await tester.pumpAndSettle();
      expect(find.text('الرابط ده محجوز أو غير صالح'), findsOneWidget);
      expect(fake.slugs, isEmpty);
    });

    testWidgets('saving a link url and rejecting a non-https one', (
      tester,
    ) async {
    tallScreen(tester);
      final fake = FakeProfileAccess(profileJson());
      await tester.pumpWidget(app(LinksPage(profile: fake)));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('link_youtube')), 'http://y.com');
      await tester.tap(find.byKey(const Key('saveLink_youtube')));
      await tester.pumpAndSettle();
      expect(fake.linkSets, isEmpty);
      expect(find.text('اكتب رابطًا يبدأ بـ https://'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('link_youtube')), 'https://youtube.com/@sami');
      await tester.tap(find.byKey(const Key('saveLink_youtube')));
      await tester.pumpAndSettle();
      expect(fake.linkSets, [('youtube', 'https://youtube.com/@sami')]);
    });
  });
}
