import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_teacher/data/repos/students_repository.dart';
import 'package:mudarris_teacher/features/settings/billing_rules_page.dart';
import 'package:mudarris_teacher/features/settings/exemption_reasons_page.dart';
import 'package:mudarris_teacher/features/settings/links_page.dart';
import 'package:mudarris_teacher/features/settings/notifications_settings_page.dart';
import 'package:mudarris_teacher/features/settings/profile_settings_page.dart';
import 'package:mudarris_teacher/features/settings/teaching_settings_page.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_students.dart';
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
  });

  group('teaching page', () {
    testWidgets('adds a subject chip and a grade, saves both', (tester) async {
      tallScreen(tester);
      final fake = FakeProfileAccess(profileJson());
      await tester.pumpWidget(app(TeachingSettingsPage(profile: fake)));
      await tester.pumpAndSettle();
      // A usual subject is a tap; any other is typed.
      await tester.tap(find.byKey(const Key('subject:فيزياء')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('otherSubject')));
      await tester.pump();
      await tester.enterText(
        find.byKey(const Key('subjectInput')),
        'علم الاجتماع',
      );
      await tester.tap(find.byKey(const Key('addSubject')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('grade:2nd_secondary')));
      await tester.pump();
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      expect(fake.patches.single, {
        'subjects': ['math', 'فيزياء', 'علم الاجتماع'],
        'gradesTaught': ['1st_secondary', '2nd_secondary'],
      });
    });

    testWidgets('a tap takes a subject or a grade off again', (tester) async {
      tallScreen(tester);
      final fake = FakeProfileAccess(
        profileJson(
          subjects: const ['math', 'فيزياء'],
          grades: const ['1st_secondary', '3rd_secondary'],
        ),
      );
      await tester.pumpWidget(app(TeachingSettingsPage(profile: fake)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('subject:فيزياء')));
      await tester.tap(find.byKey(const Key('grade:1st_secondary')));
      await tester.pump();
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      expect(fake.patches.single, {
        'subjects': ['math'],
        'gradesTaught': ['3rd_secondary'],
      });
    });

    testWidgets('refuses a 31st subject', (tester) async {
      tallScreen(tester);
      final fake = FakeProfileAccess(
        profileJson(subjects: [for (var i = 0; i < 30; i++) 's$i']),
      );
      await tester.pumpWidget(app(TeachingSettingsPage(profile: fake)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('otherSubject')));
      await tester.pump();
      await tester.enterText(find.byKey(const Key('subjectInput')), 'زيادة');
      await tester.tap(find.byKey(const Key('addSubject')));
      await tester.pump();
      expect(find.text('على الأكتر 30 مادة'), findsOneWidget);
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
      await tester.tap(find.byKey(const Key('subject:math')));
      await tester.pump();
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      expect(find.text('اختار مادة واحدة على الأقل'), findsOneWidget);
      expect(fake.patches, isEmpty);
    });

    testWidgets('a failing patch shows an Arabic message', (tester) async {
      tallScreen(tester);
      final fake = FakeProfileAccess(profileJson())
        ..patchError = StateError('x');
      await tester.pumpWidget(app(TeachingSettingsPage(profile: fake)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('grade:2nd_secondary')));
      await tester.pump();
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      expect(find.text('متحفظش. راجع البيانات وجرّب تاني.'), findsOneWidget);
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
      await tester.enterText(
        find.byKey(const Key('siblingDiscountPercent')),
        '١٢٫٥',
      );
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      final v = fake.patches.single['siblingDiscountPercent'];
      expect(v, isA<num>());
      expect(v, 12.5);
      expect(fake.patches.single.length, 1);
    });

    testWidgets('each number says what it does, as it is typed', (
      tester,
    ) async {
      tallScreen(tester);
      await tester.pumpWidget(
        app(BillingRulesPage(profile: FakeProfileAccess(profileJson()))),
      );
      await tester.pumpAndSettle();
      expect(find.text('فاتورة الشهر بتنزل لوحدها يوم 1.'), findsOneWidget);
      expect(
        find.text('الفاتورة بتبقى متأخرة بعد يوم 1 في الشهر.'),
        findsOneWidget,
      );
      await tester.enterText(find.byKey(const Key('billDay')), '٢٥');
      await tester.enterText(find.byKey(const Key('graceDays')), '5');
      await tester.pump();
      expect(find.text('فاتورة الشهر بتنزل لوحدها يوم 25.'), findsOneWidget);
      expect(
        find.text('الفاتورة بتبقى متأخرة بعد آخر الشهر بـ5 أيام.'),
        findsOneWidget,
      );
      await tester.enterText(find.byKey(const Key('graceDays')), '0');
      await tester.pump();
      expect(
        find.text('الفاتورة بتبقى متأخرة أول ما الشهر يخلص.'),
        findsOneWidget,
      );
    });

    testWidgets('when he collects sets the bill day, and a day of his own on '
        'that side stays', (tester) async {
      tallScreen(tester);
      final fake = FakeProfileAccess(profileJson(billDay: 5));
      await tester.pumpWidget(app(BillingRulesPage(profile: fake)));
      await tester.pumpAndSettle();
      String day() => tester
          .widget<TextField>(
            find.descendant(
              of: find.byKey(const Key('billDay')),
              matching: find.byType(TextField),
            ),
          )
          .controller!
          .text;
      await tester.tap(find.byKey(const Key('collect:early')));
      await tester.pump();
      expect(day(), '5');
      await tester.tap(find.byKey(const Key('collect:late')));
      await tester.pump();
      expect(day(), '25');
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      expect(fake.patches.single, {'billDay': 25});
    });

    testWidgets('three decimals and out-of-range days are refused', (
      tester,
    ) async {
      tallScreen(tester);
      final fake = FakeProfileAccess(profileJson());
      await tester.pumpWidget(app(BillingRulesPage(profile: fake)));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('siblingDiscountPercent')),
        '12.555',
      );
      await tester.enterText(find.byKey(const Key('billDay')), '29');
      await tester.enterText(find.byKey(const Key('graceDays')), '28');
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      expect(fake.patches, isEmpty);
      expect(
        find.text('من 0 لـ 100، ورقمين بعد العلامة على الأكتر'),
        findsOneWidget,
      );
      expect(find.text('من 1 لـ 28'), findsOneWidget);
      expect(find.text('من 0 لـ 27'), findsOneWidget);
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
        profileJson(
          reasons: [
            {'key': 'reason_1', 'label': 'يتيم'},
          ],
        ),
      );
      await tester.pumpWidget(app(ExemptionReasonsPage(profile: fake)));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('reasonInput')), 'أخ لمعلم');
      await tester.tap(find.byKey(const Key('addReason')));
      await tester.pumpAndSettle();
      expect(fake.patches.single, {
        'exemptionReasons': [
          {'key': 'reason_1', 'label': 'يتيم'},
          {'key': 'reason_2', 'label': 'أخ لمعلم'},
        ],
      });
      expect(find.widgetWithText(MdListRow, 'أخ لمعلم'), findsOneWidget);
    });

    testWidgets('a usual one in one tap, and a delete that can be undone', (
      tester,
    ) async {
      tallScreen(tester);
      final fake = FakeProfileAccess(profileJson());
      await tester.pumpWidget(app(ExemptionReasonsPage(profile: fake)));
      await tester.pumpAndSettle();
      expect(find.text('لسه مفيش أسباب.'), findsOneWidget);
      await tester.tap(find.byKey(const Key('usual:يتيم')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('usual:يتيم')), findsNothing);
      await tester.tap(find.byKey(const Key('deleteReason:reason_1')));
      await tester.pumpAndSettle();
      expect(fake.patches.last, {'exemptionReasons': <Object>[]});
      await tester.tap(find.text('رجّعه'));
      await tester.pumpAndSettle();
      expect(fake.patches, hasLength(3));
      expect(fake.patches.last, fake.patches.first);
      expect(find.byKey(const Key('reason:reason_1')), findsOneWidget);
    });

    testWidgets('one that students have says so and stays', (tester) async {
      tallScreen(tester);
      final fake = FakeProfileAccess(
        profileJson(
          reasons: [
            {'key': 'reason_1', 'label': 'يتيم'},
            {'key': 'reason_2', 'label': 'متفوق'},
          ],
        ),
      );
      await tester.pumpWidget(
        app(
          ExemptionReasonsPage(
            profile: fake,
            students: FakeStudentsAccess([
              for (final id in ['s1', 's2', 's3'])
                StudentEntry(
                  StudentRow.fromJson({
                    ...studentJson(id),
                    'discountType': 'free',
                    'exemptionReason': 'reason_1',
                  }),
                  pending: false,
                ),
            ]),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('مع 3 طلاب'), findsOneWidget);
      expect(find.byKey(const Key('deleteReason:reason_1')), findsNothing);
      expect(find.byKey(const Key('deleteReason:reason_2')), findsOneWidget);
    });

    testWidgets('a change that was not saved is taken back', (tester) async {
      tallScreen(tester);
      final fake = FakeProfileAccess(profileJson())
        ..patchError = Exception('full disk');
      await tester.pumpWidget(app(ExemptionReasonsPage(profile: fake)));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('reasonInput')), 'قريب');
      await tester.tap(find.byKey(const Key('addReason')));
      await tester.pumpAndSettle();
      expect(find.text('متحفظش. جرّب تاني.'), findsOneWidget);
      expect(find.text('لسه مفيش أسباب.'), findsOneWidget);
      // What was typed is still there to try again.
      expect(find.text('قريب'), findsOneWidget);
    });
  });

  group('notifications page', () {
    testWidgets('one switch turns the quiet hours on, night to morning', (
      tester,
    ) async {
      tallScreen(tester);
      final fake = FakeProfileAccess(profileJson());
      await tester.pumpWidget(app(NotificationsSettingsPage(profile: fake)));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('quietStart')), findsNothing);
      await tester.tap(find.byKey(const Key('quietHours')));
      await tester.pumpAndSettle();
      expect(find.text('10:00 م'), findsOneWidget);
      expect(find.text('8:00 ص'), findsOneWidget);
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      expect(fake.patches.single, {'quietHoursStart': 22, 'quietHoursEnd': 8});
    });

    testWidgets('the fee reminders are off until he turns them on', (
      tester,
    ) async {
      tallScreen(tester);
      final fake = FakeProfileAccess(profileJson());
      await tester.pumpWidget(app(NotificationsSettingsPage(profile: fake)));
      await tester.pumpAndSettle();
      final box = find.byKey(const Key('feeReminders'));
      expect(tester.widget<SwitchListTile>(box).value, isFalse);
      await tester.tap(box);
      await tester.pump();
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      expect(fake.patches.single, {'feeReminders': true});
    });

    testWidgets('and off again, both together', (tester) async {
      tallScreen(tester);
      final fake = FakeProfileAccess(profileJson(quietStart: 22, quietEnd: 7));
      await tester.pumpWidget(app(NotificationsSettingsPage(profile: fake)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('quietHours')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      expect(fake.patches.single, {
        'quietHoursStart': null,
        'quietHoursEnd': null,
      });
    });

    testWidgets('equal start and end are refused too', (tester) async {
      tallScreen(tester);
      final fake = FakeProfileAccess(profileJson(quietStart: 22, quietEnd: 22));
      await tester.pumpWidget(app(NotificationsSettingsPage(profile: fake)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      expect(find.text('اختار بداية ونهاية مختلفين'), findsOneWidget);
      expect(fake.patches, isEmpty);
    });

    testWidgets('an hour is picked by its square', (tester) async {
      tallScreen(tester);
      final fake = FakeProfileAccess(profileJson());
      await tester.pumpWidget(app(NotificationsSettingsPage(profile: fake)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('quietHours')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('quietEnd')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('minute:30')), findsNothing);
      await tester.tap(find.byKey(const Key('hour:7')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('saveHour')));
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
      expect(find.text('الرابط ده محجوز أو ماينفعش'), findsOneWidget);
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
      expect(find.text('تغيير الرابط محتاج إنترنت'), findsOneWidget);
    });

    testWidgets('a bad slug is refused before any request', (tester) async {
      tallScreen(tester);
      final fake = FakeProfileAccess(profileJson());
      await tester.pumpWidget(app(LinksPage(profile: fake)));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('slugInput')), '-ab');
      await tester.tap(find.byKey(const Key('saveSlug')));
      await tester.pumpAndSettle();
      expect(find.text('الرابط ده محجوز أو ماينفعش'), findsOneWidget);
      expect(fake.slugs, isEmpty);
    });

    testWidgets('one button saves every link; an emptied one is removed', (
      tester,
    ) async {
      tallScreen(tester);
      final fake = FakeProfileAccess(profileJson())
        ..links = [
          TeacherLinkRow.fromJson({
            'id': 'l1',
            'sortOrder': 0,
            'platform': 'facebook',
            'url': 'https://facebook.com/old',
          }),
        ];
      await tester.pumpWidget(app(LinksPage(profile: fake)));
      await tester.pumpAndSettle();
      Future<void> type(String platform, String text) =>
          tester.enterText(find.byKey(Key('link_$platform')), text);
      Future<void> save() async {
        await tester.tap(find.byKey(const Key('saveLinks')));
        await tester.pumpAndSettle();
      }

      await type('youtube', 'سامي');
      await save();
      expect(find.text('الرابط ده مش صحيح'), findsOneWidget);
      expect(fake.linkSets, isEmpty);
      await type('youtube', 'youtube.com/@sami');
      await type('whatsapp', '٠١٠١٢٣٤٥٦٧٨');
      await type('facebook', '');
      await save();
      expect(fake.linkSets, [
        ('youtube', 'https://youtube.com/@sami'),
        ('whatsapp', 'https://wa.me/201012345678'),
      ]);
      expect(fake.linkDeletes, ['facebook']);
    });

    test('a link is understood as people write it', () {
      String? url(String s) => linkFrom(LinkPlatform.website, s);
      expect(url('https://a.com/x'), 'https://a.com/x');
      expect(url(' www.a.com '), 'https://www.a.com');
      expect(url('http://a.com'), 'https://a.com');
      for (final bad in [
        'a',
        'a b.com',
        'javascript:alert(1)',
        'ftp://a.com',
      ]) {
        expect(url(bad), isNull, reason: bad);
      }
      // A number is a chat only under WhatsApp.
      expect(url('01012345678'), isNull);
    });
  });
}
