import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_teacher/data/repos/follow_up_repository.dart';
import 'package:mudarris_teacher/data/repos/groups_repository.dart';
import 'package:mudarris_teacher/data/repos/money_repository.dart';
import 'package:mudarris_teacher/data/repos/students_repository.dart';
import 'package:mudarris_teacher/features/whatsapp/send_center_page.dart';
import 'package:mudarris_teacher/features/whatsapp/send_round_page.dart';
import 'package:mudarris_teacher/features/whatsapp/whatsapp_routes.dart';

import '../../support/fake_attendance.dart';
import '../../support/fake_auth_cubit.dart';
import '../../support/fake_classes.dart';
import '../../support/fake_exam_results.dart';
import '../../support/fake_exams.dart';
import '../../support/fake_follow_up.dart';
import '../../support/fake_groups.dart';
import '../../support/fake_homework.dart';
import '../../support/fake_money.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_students.dart';
import '../../support/fake_templates.dart';
import '../../support/pump_app.dart';

const _s1 = '00000000-0000-4000-8000-0000000000a1';
const _s2 = '00000000-0000-4000-8000-0000000000a2';
const _s3 = '00000000-0000-4000-8000-0000000000a3';
const _g1 = '00000000-0000-4000-8000-000000000001';
const _g2 = '00000000-0000-4000-8000-000000000002';
const _today = '2026-12-04';

void main() {
  late FakeProfileAccess profileAccess;
  late FakeTemplatesAccess templates;
  late List<Uri> opened;
  late bool opens;

  setUp(() {
    templates = FakeTemplatesAccess();
    opened = [];
    opens = true;
  });

  StudentEntry student(
    String id,
    String name,
    String group, {
    String? parentPhone = '01012345678',
  }) => StudentEntry(
    StudentRow.fromJson(
      studentJson(id, name: name, groupId: group, parentPhone: parentPhone),
    ),
    pending: false,
  );

  FakeStudentsAccess students() => FakeStudentsAccess([
    student(_s1, 'أحمد علي', _g1),
    student(_s2, 'منى سعيد', _g1, parentPhone: '01112345678'),
    student(_s3, 'سارة حسن', _g2, parentPhone: null),
  ]);

  FakeGroupsAccess groups() => FakeGroupsAccess([
    for (final (id, name) in [(_g1, 'السبت'), (_g2, 'الأحد')])
      GroupEntry(GroupRow.fromJson(groupJson(id, name: name)), pending: false),
  ]);

  Future<void> pump(
    WidgetTester tester,
    SendTo to, {
    FakeAttendanceAccess? attendance,
    FakeHomeworkAccess? homework,
    FakeClassesAccess? classes,
    List<InvoiceView> invoices = const [],
    FakeAccessCodes? codes,
    FakeFollowUpAccess? followUp,
    String? groupId,
    String role = 'owner',
    List<String> perms = const [],
    Map<String, dynamic>? profile,
    Future<void> Function()? onPayTo,
  }) async {
    tallScreen(tester);
    await tester.pumpWidget(
      wrapApp(
        FakeAuthCubit(readyAs(role, perms)),
        SendRoundPage(
          key: UniqueKey(),
          to: to,
          templates: templates,
          students: students(),
          groups: groups(),
          profile: profileAccess = FakeProfileAccess(
            profile ?? profileJson(name: 'سامي'),
          ),
          onPayTo: onPayTo,
          attendance: attendance ?? FakeAttendanceAccess(),
          homework: homework,
          classes: classes,
          money: FakeMoneyAccess(initial: invoices),
          accessCodes: codes ?? FakeAccessCodes(),
          exams: FakeExamsAccess(
            exams: [
              examEntry(
                fakeExamId,
                kind: 'paper',
                status: 'finished',
                title: 'امتحان الشهر',
                paperTotal: '20.00',
              ),
            ],
          ),
          results: FakeExamResultsAccess([
            resultEntry(_s1, source: 'paper', autoScore: '4.00'),
          ]),
          followUp: followUp ?? FakeFollowUpAccess(),
          examId: fakeExamId,
          groupId: groupId,
          launch: (uri) async {
            opened.add(uri);
            return opens;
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

  String progress(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const Key('roundProgress'))).data!;

  String body(Uri u) => u.queryParameters['text']!;

  FakeAttendanceAccess absent(List<(String, String)> who) =>
      FakeAttendanceAccess(
        initial: [
          for (final (s, g) in who)
            attendanceEntry(s, g, _today, AttendanceStatus.absent),
          attendanceEntry(_s2, _g1, '2026-12-01', AttendanceStatus.absent),
        ],
      );

  testWidgets('the month report: the month that just ended first, a group at a '
      'time, and only who has something in it', (tester) async {
    const month = MonthRecord(classes: 8, absent: 1, homework: 6);
    await pump(
      tester,
      SendTo.report,
      followUp: FakeFollowUpAccess(
        months: {
          '2026-11': {_s1: month, _s3: month},
          '2026-12': {_s2: const MonthRecord(classes: 1)},
        },
      ),
      invoices: [invoiceView(_s1, '2026-11')],
    );
    expect(find.byKey(const Key('to:$_s1')), findsOneWidget);
    expect(find.byKey(const Key('to:$_s2')), findsNothing);
    expect(find.text('حضور 7 من 8 حصص، واجب اتعمل كله (6)'), findsNWidgets(2));
    await tap(tester, 'sendNext');
    expect(body(opened.single), contains('تقرير أحمد علي عن نوفمبر 2026'));
    expect(body(opened.single), contains('المتبقي من المصروفات:'));
    // Kept under the month's own name, so December starts from nobody.
    expect(templates.sent.keys, ['report:2026-11']);
    await tap(tester, 'month:2026-12');
    expect(find.byKey(const Key('to:$_s2')), findsOneWidget);
    expect(progress(tester), 'اتبعت 0 من 1');
    await tap(tester, 'toGroup:$_g2');
    expect(find.text('مفيش حاجة في الشهر ده'), findsOneWidget);
  });

  test('which month a report is for', () {
    expect(reportMonths('2026-12-04'), ['2026-11', '2026-12']);
    expect(reportMonths('2026-12-24'), ['2026-12', '2026-11']);
    expect(reportMonths('2027-01-05'), ['2026-12', '2027-01']);
    expect(reportMonths(''), isEmpty);
  });

  testWidgets('one tap a parent: the next one waits on the button', (
    tester,
  ) async {
    await pump(
      tester,
      SendTo.absent,
      attendance: absent([(_s1, _g1), (_s2, _g1), (_s3, _g2)]),
    );
    // Sara has no number: she is listed, but the round is two.
    expect(progress(tester), 'اتبعت 0 من 2');
    expect(find.text('مفيش رقم'), findsOneWidget);
    expect(find.text('ابعت لولي أمر أحمد علي'), findsOneWidget);
    await tap(tester, 'sendNext');
    expect(opened.single.host, 'wa.me');
    expect(opened.single.path, '/201012345678');
    expect(body(opened.single), contains('أحمد علي'));
    expect(body(opened.single), contains('السبت'));
    expect(body(opened.single), isNot(contains('{')));
    expect(progress(tester), 'اتبعت 1 من 2');
    expect(find.text('ابعت لولي أمر منى سعيد'), findsOneWidget);
    await tap(tester, 'sendNext');
    expect(opened.last.path, '/201112345678');
    expect(progress(tester), 'اتبعت للكل');
    expect(find.byKey(const Key('sendNext')), findsNothing);
  });

  testWidgets('homework not done, with the homework itself in the message', (
    tester,
  ) async {
    await pump(
      tester,
      SendTo.homework,
      homework: FakeHomeworkAccess(
        initial: [
          homeworkEntry(_s1, _g1, _today, HomeworkStatus.notDone),
          homeworkEntry(_s2, _g1, _today, HomeworkStatus.done),
          homeworkEntry(_s3, _g2, '2026-12-01', HomeworkStatus.notDone),
        ],
      ),
      classes: FakeClassesAccess(
        initial: [
          // What was given today is for the next class.
          classDay(_g1, _today, homework: 'ص 44'),
          classDay(_g1, '2026-11-28', homework: 'ص 40'),
        ],
      ),
    );
    expect(progress(tester), 'اتبعت 0 من 1');
    await tap(tester, 'sendNext');
    expect(body(opened.single), contains('أحمد علي'));
    expect(body(opened.single), contains('الواجب: ص 40'));
    expect(templates.sent.keys, ['homework:$_today']);
  });

  testWidgets('homework nobody wrote down leaves no empty line', (
    tester,
  ) async {
    await pump(
      tester,
      SendTo.homework,
      homework: FakeHomeworkAccess(
        initial: [homeworkEntry(_s1, _g1, _today, HomeworkStatus.notSubmitted)],
      ),
    );
    await tap(tester, 'sendNext');
    expect(body(opened.single), isNot(contains('الواجب:')));
  });

  testWidgets('coming back does not start over', (tester) async {
    final marks = absent([(_s1, _g1), (_s2, _g1)]);
    await pump(tester, SendTo.absent, attendance: marks, groupId: _g1);
    await tap(tester, 'sendNext');
    // The same day from the full list: Ahmed's parent was told already.
    await pump(tester, SendTo.absent, attendance: marks);
    expect(progress(tester), 'اتبعت 1 من 2');
    expect(find.text('ابعت لولي أمر منى سعيد'), findsOneWidget);
  });

  testWidgets('when WhatsApp does not open nobody is marked as told', (
    tester,
  ) async {
    opens = false;
    await pump(tester, SendTo.absent, attendance: absent([(_s1, _g1)]));
    await tap(tester, 'sendNext');
    expect(find.byKey(const Key('roundError')), findsOneWidget);
    expect(progress(tester), 'اتبعت 0 من 1');
    expect(templates.sent, isEmpty);
  });

  testWidgets('a debt over many months is one message with the whole sum', (
    tester,
  ) async {
    await pump(
      tester,
      SendTo.owing,
      invoices: [
        invoiceView(_s1, '2026-12', collected: '50.00'),
        invoiceView(_s1, '2026-11'),
        invoiceView(_s2, '2026-12', collected: '300.00', status: 'paid'),
      ],
    );
    expect(progress(tester), 'اتبعت 0 من 1');
    expect(find.text('عليه 550 ج.م'), findsOneWidget);
    await tap(tester, 'sendNext');
    expect(body(opened.single), contains('550'));
    expect(body(opened.single), contains('نوفمبر 2026 وديسمبر 2026'));
  });

  testWidgets('a reminder says where to transfer, once the owner named it', (
    tester,
  ) async {
    final owes = [invoiceView(_s1, '2026-12')];
    var asked = 0;
    Future<void> add() async => asked++;
    await pump(tester, SendTo.owing, invoices: owes, onPayTo: add);
    await tap(tester, 'addPayTo');
    expect(asked, 1);
    await tap(tester, 'sendNext');
    expect(body(opened.single), isNot(contains('للتحويل')));

    templates.sent.clear();
    await pump(
      tester,
      SendTo.owing,
      invoices: owes,
      onPayTo: add,
      profile: profileJson(
        payWallet: '01012345678',
        payInstapay: 'sami@instapay',
      ),
    );
    expect(find.byKey(const Key('addPayTo')), findsNothing);
    await tap(tester, 'sendNext');
    expect(
      body(opened.last),
      contains('للتحويل: محفظة 01012345678، أو إنستاباي sami@instapay\n'),
    );

    // Not an assistant's to name.
    await pump(
      tester,
      SendTo.owing,
      invoices: owes,
      onPayTo: add,
      role: 'assistant',
      perms: const ['send_whatsapp', 'view_invoices', 'manage_settings'],
    );
    expect(find.byKey(const Key('addPayTo')), findsNothing);
  });

  testWidgets('the app may remind the parents by itself, from here too', (
    tester,
  ) async {
    await pump(tester, SendTo.owing, invoices: [invoiceView(_s1, '2026-12')]);
    final box = find.byKey(const Key('feeReminders'));
    expect(tester.widget<Switch>(box).value, isFalse);
    await tap(tester, 'feeReminders');
    expect(tester.widget<Switch>(box).value, isTrue);
    expect(profileAccess.patches, [
      {'feeReminders': true},
    ]);
    // The setting is not everybody's, and it is about money alone.
    await pump(
      tester,
      SendTo.owing,
      invoices: [invoiceView(_s1, '2026-12')],
      role: 'cashier',
      perms: const ['send_whatsapp', 'view_invoices'],
    );
    expect(box, findsNothing);
    await pump(tester, SendTo.absent, attendance: absent([(_s1, _g1)]));
    expect(box, findsNothing);
  });

  testWidgets('a mark goes with the exam and out of how many', (tester) async {
    await pump(tester, SendTo.results);
    // What is read before sending is the whole message: the mark is near its end.
    final preview = tester.widget<Text>(
      find.descendant(
        of: find.byKey(const Key('roundPreview')),
        matching: find.byType(Text),
      ),
    );
    expect(preview.maxLines, isNull);
    expect(preview.data, contains('4/10 (40%)'));
    await tap(tester, 'sendNext');
    expect(body(opened.single), contains('امتحان الشهر'));
    expect(body(opened.single), contains('4/10 (40%)'));
  });

  group('a message to a group', () {
    final box = find.descendant(
      of: find.byKey(const Key('roundText')),
      matching: find.byType(TextField),
    );

    testWidgets('typed once, kept, and a second one the same day', (
      tester,
    ) async {
      await pump(tester, SendTo.group, groupId: _g1);
      await tap(tester, 'sendNext');
      expect(find.text('اكتب الرسالة الأول.'), findsOneWidget);
      expect(opened, isEmpty);
      await tester.enterText(box, 'حصة بكرة الساعة 6.');
      await tester.pump();
      await tap(tester, 'sendNext');
      expect(body(opened.single), 'حصة بكرة الساعة 6.');
      // The phone closed the app behind WhatsApp: the text and the place are still there.
      await pump(tester, SendTo.group, groupId: _g1);
      expect(progress(tester), 'اتبعت 1 من 2');
      await tap(tester, 'sendNext');
      expect(body(opened.last), 'حصة بكرة الساعة 6.');
      expect(progress(tester), 'اتبعت للكل');
      await tap(tester, 'newRound');
      expect(progress(tester), 'اتبعت 0 من 2');
      expect(tester.widget<TextField>(box).controller!.text, isEmpty);
    });

    testWidgets('the group can be chosen here', (tester) async {
      await pump(tester, SendTo.group);
      expect(find.text('اختار المجموعة'), findsOneWidget);
      expect(find.byKey(const Key('sendNext')), findsNothing);
      expect(find.byKey(const Key('sendToChat')), findsNothing);
      await tap(tester, 'toGroup:$_g1');
      expect(progress(tester), 'اتبعت 0 من 2');
    });

    MdButtonKind kind(WidgetTester tester, String key) =>
        tester.widget<MdButton>(find.byKey(Key(key))).kind;

    testWidgets('one message on the group chat is for everybody', (
      tester,
    ) async {
      await pump(tester, SendTo.group, groupId: _g1);
      expect(kind(tester, 'sendToChat'), MdButtonKind.primary);
      await tap(tester, 'sendToChat');
      expect(find.text('اكتب الرسالة الأول.'), findsOneWidget);
      expect(opened, isEmpty);
      await tester.enterText(box, 'يا أهالي {المجموعة}، بكرة إجازة. {المدرس}');
      await tester.pump();
      await tap(tester, 'sendToChat');
      // No number in it: the teacher picks the chat in WhatsApp.
      expect(opened.single.path, '/');
      expect(body(opened.single), 'يا أهالي السبت، بكرة إجازة. مستر سامي');
      expect(progress(tester), 'اتبعت على الجروب');
      expect(find.byKey(const Key('sendToChat')), findsNothing);

      // Still known after the app was closed, and one parent can get it alone.
      await pump(tester, SendTo.group, groupId: _g1);
      expect(progress(tester), 'اتبعت على الجروب');
      expect(kind(tester, 'newRound'), MdButtonKind.primary);
      await tap(tester, 'sendNext');
      expect(opened.last.path, '/201012345678');
      await tap(tester, 'newRound');
      expect(progress(tester), 'اتبعت 0 من 2');
      expect(find.byKey(const Key('sendToChat')), findsOneWidget);
    });

    testWidgets('words about one student never go on the group chat', (
      tester,
    ) async {
      await pump(tester, SendTo.group, groupId: _g1);
      await tester.enterText(box, 'أهلًا بولي أمر {اسم_الطالب}');
      await tester.pump();
      expect(find.byKey(const Key('sendToChat')), findsNothing);
      expect(kind(tester, 'sendNext'), MdButtonKind.primary);
    });

    testWidgets('begun one by one, the next parent stays the first button', (
      tester,
    ) async {
      await pump(tester, SendTo.group, groupId: _g1);
      await tester.enterText(box, 'بكرة إجازة');
      await tester.pump();
      await tap(tester, 'sendNext');
      expect(kind(tester, 'sendNext'), MdButtonKind.primary);
      expect(kind(tester, 'sendToChat'), MdButtonKind.secondary);
    });

    testWidgets('a group without one number still has its chat', (
      tester,
    ) async {
      await pump(tester, SendTo.group, groupId: _g2);
      expect(find.byKey(const Key('sendNext')), findsNothing);
      expect(kind(tester, 'sendToChat'), MdButtonKind.primary);
    });

    testWidgets('a round that is not one text has no group chat', (
      tester,
    ) async {
      await pump(tester, SendTo.codes, groupId: _g1);
      expect(find.byKey(const Key('sendToChat')), findsNothing);
      expect(find.byKey(const Key('sendNext')), findsOneWidget);
    });
  });

  testWidgets('the codes go to the parent with the link', (tester) async {
    await pump(tester, SendTo.codes);
    await tap(tester, 'sendNext');
    expect(body(opened.single), contains('AAAA-BBBB-CCCC'));
    expect(body(opened.single), endsWith('/parent#AAAA-BBBB-CCCC'));
  });

  testWidgets('the consent round is for who has not agreed', (tester) async {
    final codes = FakeAccessCodes()
      ..consentStatus = 'none'
      ..withoutConsent = {_s2};
    await pump(tester, SendTo.consent, codes: codes);
    expect(progress(tester), 'اتبعت 0 من 1');
    expect(find.text('أحمد علي'), findsNothing);
    await tap(tester, 'sendNext');
    expect(opened.single.path, '/201112345678');
    expect(body(opened.single), startsWith('محتاجين موافقة ولي الأمر'));
    codes.withoutConsent = {};
    await pump(tester, SendTo.consent, codes: codes);
    expect(find.text('الكل وافق'), findsOneWidget);
  });

  testWidgets('needs send_whatsapp and what the round is about', (
    tester,
  ) async {
    for (final perms in [
      ['view_attendance', 'view_students'],
      ['send_whatsapp', 'view_students'],
    ]) {
      await pump(
        tester,
        SendTo.absent,
        attendance: absent([(_s1, _g1)]),
        role: 'assistant',
        perms: perms,
      );
      expect(find.byKey(const Key('sendNext')), findsNothing, reason: '$perms');
      expect(find.text('أحمد علي'), findsNothing, reason: '$perms');
    }
  });

  testWidgets('the centre counts who is waiting to be told', (tester) async {
    tallScreen(tester);
    await tester.pumpWidget(
      wrapApp(
        FakeAuthCubit(readyAs('owner')),
        SendCenterPage(
          students: students(),
          groups: groups(),
          attendance: absent([(_s1, _g1), (_s2, _g1)]),
          homework: FakeHomeworkAccess(
            initial: [homeworkEntry(_s1, _g1, _today, HomeworkStatus.notDone)],
          ),
          money: FakeMoneyAccess(
            initial: [invoiceView(_s1, '2026-12'), invoiceView(_s1, '2026-11')],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Finder on(SendTo to, String text) => find.descendant(
      of: find.byKey(Key('send:${to.name}')),
      matching: find.text(text),
    );
    expect(on(SendTo.absent, '2'), findsOneWidget);
    expect(on(SendTo.homework, '1'), findsOneWidget);
    expect(on(SendTo.owing, '1'), findsOneWidget);
    expect(find.byKey(const Key('openTemplates')), findsOneWidget);
    expect(find.byKey(const Key('send:consent')), findsNothing);
  });

  testWidgets('the centre has a line for the consent only while it is asked', (
    tester,
  ) async {
    tallScreen(tester);
    Future<void> centre(FakeAccessCodes codes, [List<String>? perms]) async {
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(
            perms == null ? readyAs('owner') : readyAs('assistant', perms),
          ),
          SendCenterPage(
            key: UniqueKey(),
            students: students(),
            groups: groups(),
            accessCodes: codes,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final line = find.byKey(const Key('send:consent'));
    await centre(FakeAccessCodes());
    expect(line, findsNothing);
    final asked = FakeAccessCodes()
      ..consentStatus = 'none'
      ..withoutConsent = {_s1, _s2};
    await centre(asked);
    expect(find.descendant(of: line, matching: find.text('2')), findsOneWidget);
    await centre(asked, ['send_whatsapp', 'view_students']);
    expect(line, findsNothing);
    await centre(asked..consentError = Exception('offline'));
    expect(line, findsNothing);
  });
}
