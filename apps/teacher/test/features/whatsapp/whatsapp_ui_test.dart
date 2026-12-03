import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/app/app.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/core/teacher_copy.dart';
import 'package:mudarris_teacher/features/money/invoice_actions.dart';
import 'package:mudarris_teacher/features/shell/more_page.dart';
import 'package:mudarris_teacher/features/students/student_detail_page.dart';
import 'package:mudarris_teacher/features/students/student_tabs.dart';
import 'package:mudarris_teacher/features/whatsapp/send_sheet.dart';
import 'package:mudarris_teacher/features/whatsapp/template_vars.dart';
import 'package:mudarris_teacher/features/whatsapp/templates_page.dart';
import 'package:mudarris_teacher/features/whatsapp/templates_repository.dart';
import 'package:mudarris_teacher/features/whatsapp/whatsapp_routes.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_money.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_students.dart';
import '../../support/fake_sync.dart';
import '../../support/fake_templates.dart';
import '../../support/pump_app.dart';

const _s1 = '00000000-0000-4000-8000-0000000000a1';

TeacherCopy _copy() =>
    TeacherCopy(TeacherProfileRow.fromJson(profileJson(name: 'سامي')));

StudentRow _student({String? phone, String? parentPhone}) =>
    StudentRow.fromJson(
      studentJson(
        _s1,
        name: 'منى سعيد',
        phone: phone,
        parentPhone: parentPhone,
      ),
    );

void main() {
  late FakeTemplatesAccess templates;
  final launched = <Uri>[];
  var launchResult = true;

  setUp(() {
    templates = FakeTemplatesAccess();
    launched.clear();
    launchResult = true;
  });

  Future<bool> launch(Uri u) async {
    launched.add(u);
    return launchResult;
  }

  Future<void> pumpSheet(
    WidgetTester tester, {
    StudentRow? student,
    bool canSend = true,
    SendContext send = const SendContext(),
  }) async {
    tallScreen(tester);
    await tester.pumpWidget(
      wrapApp(
        FakeAuthCubit(readyAs('owner')),
        SendSheet(
          templates: templates,
          student: student ?? _student(parentPhone: '01012345678'),
          copy: _copy(),
          canSend: canSend,
          context: send,
          launch: launch,
          onClose: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('SendSheet', () {
    testWidgets('opens wa.me on the normalised phone with the rendered text', (
      tester,
    ) async {
      await pumpSheet(
        tester,
        student: _student(parentPhone: '+20 101 234 5678'),
        send: SendContext(
          month: '2026-12',
          amount: Money.parse('300.00'),
          remaining: Money.parse('100.00'),
          groupName: 'ثالثة',
        ),
      );
      await tester.tap(find.byKey(const Key('sendWhatsapp')));
      await tester.pumpAndSettle();
      expect(launched, hasLength(1));
      final u = launched.single;
      expect(u.host, 'wa.me');
      expect(u.path, '/201012345678');
      final text = u.queryParameters['text']!;
      expect(text, contains('منى سعيد'));
      expect(text, contains('100 ج.م'));
      expect(text, contains('ثالثة'));
      // {المدرس} is TeacherCopy.titleWithName.
      expect(text, contains('مستر سامي'));
      expect(text, isNot(contains('{')));
    });

    testWidgets('the first template follows the context kind', (tester) async {
      await pumpSheet(
        tester,
        send: const SendContext(
          kind: TemplateKind.examResult,
          examName: 'شهري',
          score: '8 / 10',
        ),
      );
      final field = tester.widget<TextField>(
        find.descendant(
          of: find.byKey(const Key('messageText')),
          matching: find.byType(TextField),
        ),
      );
      expect(field.controller!.text, contains('شهري'));
      expect(field.controller!.text, contains('8 / 10'));
    });

    testWidgets('an invalid phone shows the Arabic error and sends nothing', (
      tester,
    ) async {
      await pumpSheet(tester, student: _student(parentPhone: '12345'));
      expect(find.text(kInvalidPhoneAr), findsOneWidget);
      await tester.tap(find.byKey(const Key('sendWhatsapp')));
      await tester.pumpAndSettle();
      expect(launched, isEmpty);
    });

    testWidgets('the send button is hidden without send_whatsapp', (
      tester,
    ) async {
      await pumpSheet(tester, canSend: false);
      expect(find.byKey(const Key('sendWhatsapp')), findsNothing);
      expect(find.byKey(const Key('messageText')), findsOneWidget);
    });

    testWidgets('a launcher that fails shows an error', (tester) async {
      launchResult = false;
      await pumpSheet(tester);
      await tester.tap(find.byKey(const Key('sendWhatsapp')));
      await tester.pumpAndSettle();
      expect(find.text(kWhatsAppOpenFailedAr), findsOneWidget);
    });
  });

  group('student screen entry', () {
    Future<void> pumpStudent(WidgetTester tester, List<String> perms) async {
      tallScreen(tester);
      final students = FakeStudentsAccess([
        studentEntry(_s1, parentPhone: '01012345678'),
      ]);
      final profile = FakeProfileAccess(profileJson());
      final sync = FakeSyncAccess()
        ..templates = templates
        ..students = students
        ..profile = profile;
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs('assistant', perms)),
          AppServices(
            sync: sync,
            recovery: null,
            child: StudentDetailPage(
              students: students,
              studentId: _s1,
              tabs: kStudentTabs,
              profile: profile,
              launch: launch,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('the button opens the sheet and sends to the guardian', (
      tester,
    ) async {
      await pumpStudent(tester, const ['view_students', 'send_whatsapp']);
      await tester.tap(find.byKey(const Key('whatsappStudent')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('messageText')), findsOneWidget);
      await tester.tap(find.byKey(const Key('sendWhatsapp')));
      await tester.pumpAndSettle();
      expect(launched.single.path, '/201012345678');
      // The sheet closed on its own context.
      expect(find.byKey(const Key('messageText')), findsNothing);
    });

    testWidgets('no button without send_whatsapp', (tester) async {
      await pumpStudent(tester, const ['view_students']);
      expect(find.byKey(const Key('whatsappStudent')), findsNothing);
    });
  });

  group('templates page', () {
    Future<void> pumpPage(
      WidgetTester tester,
      String role,
      List<String> p,
    ) async {
      tallScreen(tester);
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs(role, p)),
          TemplatesPage(templates: templates),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('lists the seeded defaults', (tester) async {
      await pumpPage(tester, 'staff', const ['send_whatsapp']);
      expect(find.text('تذكير بالمصروفات'), findsOneWidget);
      expect(find.text('إشعار غياب'), findsOneWidget);
      expect(find.text('نتيجة امتحان'), findsOneWidget);
    });

    testWidgets('fails closed without send_whatsapp', (tester) async {
      await pumpPage(tester, 'staff', const ['view_students']);
      expect(find.byKey(const Key('addTemplate')), findsNothing);
      expect(find.text('إشعار غياب'), findsNothing);
    });

    testWidgets('create a custom template through the dialog', (tester) async {
      await pumpPage(tester, 'staff', const ['send_whatsapp']);
      await tester.tap(find.byKey(const Key('addTemplate')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('templateTitle')),
          matching: find.byType(TextField),
        ),
        'تهنئة',
      );
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('templateBody')),
          matching: find.byType(TextField),
        ),
        'مبروك {اسم_الطالب}',
      );
      await tester.tap(find.byKey(const Key('saveTemplate')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('saveTemplate')), findsNothing);
      expect(find.text('تهنئة'), findsOneWidget);
    });

    testWidgets('a blank body shows the error and keeps the dialog', (
      tester,
    ) async {
      await pumpPage(tester, 'staff', const ['send_whatsapp']);
      await tester.tap(find.byKey(const Key('addTemplate')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('templateTitle')),
          matching: find.byType(TextField),
        ),
        'فاضي',
      );
      await tester.tap(find.byKey(const Key('saveTemplate')));
      await tester.pumpAndSettle();
      expect(find.text('اكتب نص الرسالة.'), findsOneWidget);
    });
  });

  group('route /more/whatsapp', () {
    final owner = readyAs('owner');
    final sender = readyAs('staff', ['send_whatsapp']);
    final none = readyAs('staff', ['view_students']);

    test('listed under المزيد with send_whatsapp', () {
      expect(
        kMoreEntries.singleWhere((e) => e.route == kWhatsAppRoute).perm,
        'send_whatsapp',
      );
    });

    test('matches by section prefix and needs send_whatsapp', () {
      expect(authRedirect(owner, kWhatsAppRoute), isNull);
      expect(authRedirect(sender, kWhatsAppRoute), isNull);
      expect(authRedirect(none, kWhatsAppRoute), '/more');
      // A nested page is held to the section's permission...
      expect(authRedirect(none, '$kWhatsAppRoute/anything'), '/more');
      // ...and an unknown nested page goes to the section page.
      expect(authRedirect(sender, '$kWhatsAppRoute/anything'), kWhatsAppRoute);
      expect(authRedirect(sender, '/more/whatsappX'), '/more');
    });

    testWidgets('opens the templates page under the real router', (
      tester,
    ) async {
      tallScreen(tester);
      final auth = FakeAuthCubit(readyAs('staff', const ['send_whatsapp']));
      final router = buildRouter(auth: auth);
      final sync = FakeSyncAccess()..templates = templates;
      await tester.pumpWidget(
        TeacherApp(router: router, auth: auth, sync: sync),
      );
      await tester.pumpAndSettle();
      router.go(kWhatsAppRoute);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('addTemplate')), findsOneWidget);
      expect(
        router.routerDelegate.currentConfiguration.uri.toString(),
        kWhatsAppRoute,
      );
    });
  });

  group('invoice entry', () {
    Future<void> pumpInvoice(
      WidgetTester tester,
      List<String> perms, {
      String status = 'pending',
    }) async {
      tallScreen(tester);
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs('assistant', perms)),
          ActionableInvoiceCard(
            money: FakeMoneyAccess(),
            view: invoiceView(_s1, '2026-12', status: status),
            studentName: 'منى',
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final key = Key('remind:${invoiceView(_s1, '2026-12').row.id}');

    testWidgets('the reminder needs send_whatsapp and something owed', (
      tester,
    ) async {
      await pumpInvoice(tester, const ['view_invoices', 'send_whatsapp']);
      expect(find.byKey(key), findsOneWidget);
    });

    testWidgets('hidden without send_whatsapp', (tester) async {
      await pumpInvoice(tester, const ['view_invoices']);
      expect(find.byKey(key), findsNothing);
    });

    testWidgets('hidden for a cancelled invoice', (tester) async {
      await pumpInvoice(tester, const [
        'view_invoices',
        'send_whatsapp',
      ], status: 'cancelled');
      expect(find.byKey(key), findsNothing);
    });
  });
}
