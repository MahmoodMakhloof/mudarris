import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_teacher/core/pick_sheets.dart';
import 'package:mudarris_teacher/core/tenant_clock.dart';
import 'package:mudarris_teacher/data/repos/groups_repository.dart';
import 'package:mudarris_teacher/data/repos/students_repository.dart';
import 'package:mudarris_teacher/features/students/student_import_page.dart';
import 'package:mudarris_teacher/features/students/student_lines.dart';
import 'package:mudarris_teacher/features/subscription/plan_preflight.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_groups.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_students.dart';
import '../../support/pump_app.dart';

const _s1 = '00000000-0000-4000-8000-0000000000a1';
const _g1 = '00000000-0000-4000-8000-000000000001';
const _g2 = '00000000-0000-4000-8000-000000000002';

FakeGroupsAccess groups() => FakeGroupsAccess([
  for (final (id, name) in [(_g1, 'السبت'), (_g2, 'الأحد')])
    GroupEntry(GroupRow.fromJson(groupJson(id, name: name)), pending: false),
]);

void main() {
  group('reading a pasted list', () {
    List<String> read(String text) => [
      for (final l in parseStudentLines(text))
        [l.name, ...l.phones, ?l.problem].join(' | '),
    ];

    test('a name with a number after it, before it, or none', () {
      expect(
        read(
          'أحمد علي 01012345678\n'
          '01112345678 منى سعيد\n'
          '\n'
          'سارة',
        ),
        ['أحمد علي | 01012345678', 'منى سعيد | 01112345678', 'سارة'],
      );
    });

    test('a sheet copied from Excel: heading, columns, a lost zero', () {
      expect(
        read(
          'م\tاسم الطالب\tرقم ولي الأمر\tرقم الطالب\r\n'
          '1\tأحمد علي\t1012345678\t01112345678\r\n'
          '2\tمنى سعيد\t+20 100 123 4567\t\r\n',
        ),
        ['أحمد علي | 01012345678 | 01112345678', 'منى سعيد | 01001234567'],
      );
    });

    test('line numbers, Arabic digits, dashes, commas and brackets', () {
      expect(
        read(
          '١- أحمد علي – ٠١٠١٢٣٤٥٦٧٨\n'
          '2) منى سعيد، 0111-234-5678\n'
          '3 سارة: (010) 1234 5679\n'
          '4. هدى 01012345670 01012345671',
        ),
        [
          'أحمد علي | 01012345678',
          'منى سعيد | 01112345678',
          'سارة | 01012345679',
          'هدى | 01012345670 | 01012345671',
        ],
      );
    });

    test('the direction marks WhatsApp puts around a number are dropped', () {
      expect(read('أحمد علي: \u202a+20 10 12345678\u202c\u200f'), [
        'أحمد علي | 01012345678',
      ]);
    });

    test('a short number stays in the name, a long wrong one is told', () {
      expect(read('أحمد 2\nمنى 0101234\nسارة 966501234567'), [
        'أحمد 2',
        'منى | رقم غلط',
        'سارة | رقم غلط',
      ]);
    });

    test('what cannot be added says why', () {
      final l = parseStudentLines(
        'احمد على 01012345678\n'
        'منى 0101234\n'
        '01012345678\n'
        'سارة\n'
        'ساره',
        existing: ['أحمد علي'],
      );
      expect(
        [for (final x in l) x.problem],
        ['موجود قبل كده', 'رقم غلط', 'مفيش اسم', null, 'موجود قبل كده'],
      );
    });

    test('a student called «اسماء» is not taken for a heading', () {
      expect(parseStudentLines('اسماء محمد').single.ok, isTrue);
      expect(parseStudentLines('الاسم\nأحمد').single.name, 'أحمد');
    });
  });

  group('the page', () {
    late FakeStudentsAccess students;

    Future<void> pump(
      WidgetTester tester, {
      String? groupId = _g1,
      Future<StudentRoom?> Function()? room,
      String role = 'owner',
      List<String> perms = const [],
      DateTime? now,
      FakeGroupsAccess? of,
    }) async {
      if (now != null) {
        phoneClock = () => now;
        addTearDown(() => phoneClock = DateTime.now);
      }
      tallScreen(tester);
      students = FakeStudentsAccess([
        StudentEntry(
          StudentRow.fromJson(studentJson(_s1, name: 'هدى', groupId: _g1)),
          pending: false,
        ),
      ]);
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs(role, perms)),
          StudentImportPage(
            students: students,
            groups: of ?? groups(),
            profile: now == null ? null : FakeProfileAccess(profileJson()),
            groupId: groupId,
            room: room,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final box = find.descendant(
      of: find.byKey(const Key('studentLines')),
      matching: find.byType(TextField),
    );

    Future<void> save(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
    }

    testWidgets('a list becomes students of the group, parents’ phones', (
      tester,
    ) async {
      await pump(tester);
      expect(
        tester.widget<MdButton>(find.byKey(const Key('save'))).onPressed,
        isNull,
      );
      await tester.enterText(
        box,
        'أحمد علي 01012345678 01112345678\nهدى\nمنى سعيد',
      );
      await tester.pump();
      // Hoda is in the group already.
      expect(find.text('ضيف طالبين'), findsOneWidget);
      expect(find.text('موجود قبل كده'), findsOneWidget);
      await save(tester);
      final [a, m] = students.created;
      expect(
        (a.name, a.parentPhone, a.phone, a.groupId),
        ('أحمد علي', '01012345678', '01112345678', _g1),
      );
      expect((m.name, m.parentPhone, m.phone), ('منى سعيد', null, null));
    });

    testWidgets('the numbers can be the students’ own', (tester) async {
      await pump(tester);
      expect(find.byKey(const Key('phoneOfStudent')), findsNothing);
      await tester.enterText(box, 'أحمد علي 01012345678');
      await tester.pump();
      await tester.tap(find.byKey(const Key('phoneOfStudent')));
      await tester.tap(find.byKey(const Key('group:$_g2')));
      await tester.pumpAndSettle();
      await save(tester);
      final a = students.created.single;
      expect((a.phone, a.parentPhone, a.groupId), ('01012345678', null, _g2));
    });

    testWidgets('late in the month a list starts with the next one, and the '
        'teacher may say otherwise', (tester) async {
      await pump(tester, now: DateTime.utc(2026, 12, 24, 10));
      await tester.enterText(box, 'أحمد علي\nمنى سعيد');
      await tester.pumpAndSettle();
      PickCell cell(String s) => tester.widget(find.byKey(Key('start:$s')));
      expect(
        [
          for (final s in ['whole', 'half', 'next']) cell(s).label,
        ],
        ['ديسمبر', 'نص ديسمبر', 'يناير'],
      );
      expect(cell('next').selected, isTrue);
      expect(find.text('ديسمبر مش هيتحسب.'), findsOneWidget);
      await tester.tap(find.byKey(const Key('start:half')));
      await tester.pumpAndSettle();
      expect(find.text('على كل طالب 125 ج.م عن نص ديسمبر.'), findsOneWidget);
      await tester.tap(find.byKey(const Key('start:whole')));
      await tester.pumpAndSettle();
      expect(find.text('على كل طالب 250 ج.م عن ديسمبر.'), findsOneWidget);
      await save(tester);
      expect({for (final s in students.created) s.joinDate}, {'2026-12-01'});
    });

    testWidgets(
      'untouched, the late list joins on the first of the next month',
      (tester) async {
        await pump(tester, now: DateTime.utc(2026, 12, 24, 10));
        await tester.enterText(box, 'أحمد علي');
        await tester.pumpAndSettle();
        await save(tester);
        expect(students.created.single.joinDate, '2027-01-01');
      },
    );

    testWidgets('early in the month it starts with this one, today', (
      tester,
    ) async {
      await pump(tester, now: DateTime.utc(2026, 12, 5, 10));
      await tester.enterText(box, 'أحمد علي');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('start:half')), findsNothing);
      await save(tester);
      expect(students.created.single.joinDate, isNull);
    });

    testWidgets('a group by the class has no month to start with', (
      tester,
    ) async {
      await pump(
        tester,
        now: DateTime.utc(2026, 12, 24, 10),
        of: FakeGroupsAccess([
          GroupEntry(
            GroupRow.fromJson({
              ...groupJson(_g1),
              'billingMode': 'per_session',
            }),
            pending: false,
          ),
        ]),
      );
      await tester.enterText(box, 'أحمد علي');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('startNote')), findsNothing);
      await save(tester);
      expect(students.created.single.joinDate, isNull);
    });

    testWidgets('paste brings what was copied, after what is there', (
      tester,
    ) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => call.method == 'Clipboard.getData'
            ? {'text': 'أحمد علي\nمنى سعيد\n'}
            : null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await pump(tester);
      await tester.enterText(box, 'سارة');
      await tester.tap(find.byKey(const Key('pasteLines')));
      await tester.pumpAndSettle();
      expect(find.text('ضيف 3 طلاب'), findsOneWidget);
    });

    testWidgets('without edit_students there is no list', (tester) async {
      await pump(tester, role: 'assistant', perms: const ['view_students']);
      expect(find.byKey(const Key('studentLines')), findsNothing);
    });
  });
}
