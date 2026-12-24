import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_teacher/data/repos/groups_repository.dart';
import 'package:mudarris_teacher/data/repos/students_repository.dart';
import 'package:mudarris_teacher/features/attendance/roll_call_page.dart';
import 'package:mudarris_teacher/features/classes/group_classes.dart';
import 'package:mudarris_teacher/features/groups/groups_list_page.dart';
import 'package:mudarris_teacher/features/groups/week_timetable.dart';

import '../../support/fake_attendance.dart';
import '../../support/fake_auth_cubit.dart';
import '../../support/fake_classes.dart';
import '../../support/fake_groups.dart';
import '../../support/fake_question_bank.dart';
import '../../support/fake_students.dart';
import '../../support/pump_app.dart';

const _g1 = '00000000-0000-4000-8000-000000000001';
const _g2 = '00000000-0000-4000-8000-000000000002';
const _s1 = '00000000-0000-4000-8000-0000000000a1';
const _s2 = '00000000-0000-4000-8000-0000000000a2';

/// Friday; both groups meet on Saturday at five.
const _today = '2026-12-04';

GroupRow _group(String id, String name) =>
    GroupRow.fromJson(groupJson(id, name: name));

FakeGroupsAccess _groups() => FakeGroupsAccess([
  GroupEntry(_group(_g1, 'تالتة'), pending: false),
  GroupEntry(_group(_g2, 'تانية'), pending: false),
]);

void main() {
  late FakeClassesAccess classes;
  final launched = <Uri>[];
  var opens = true;

  Future<bool> launch(Uri uri) async {
    launched.add(uri);
    return opens;
  }

  setUp(() {
    classes = FakeClassesAccess();
    launched.clear();
    opens = true;
  });

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  Finder box(String key) => find.descendant(
    of: find.byKey(Key(key)),
    matching: find.byType(TextField),
  );

  Future<void> openAll(
    WidgetTester tester, {
    String role = 'owner',
    List<String> perms = const [],
  }) async {
    tallScreen(tester);
    await tester.pumpWidget(
      wrapApp(
        FakeAuthCubit(readyAs(role, perms)),
        GroupClassesPage(
          classes: classes,
          groups: _groups(),
          groupId: _g1,
          bank: FakeQuestionBankAccess(
            lessons: [lessonEntry('l1', name: 'الدوال')],
          ),
          launch: launch,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  bool enabled(WidgetTester tester, String key) =>
      tester.widget<MdButton>(find.byKey(Key(key))).onPressed != null;

  group('changing a class', () {
    testWidgets('cancelled in two taps, and back', (tester) async {
      await openAll(tester);
      await tap(tester, 'coming:2026-12-05:17:00');
      // Nothing to save until it is said what happened.
      expect(enabled(tester, 'savePlan'), isFalse);
      expect(find.byKey(const Key('unplan')), findsNothing);
      await tap(tester, 'plan:cancelled');
      await tap(tester, 'savePlan');
      expect(classes.planned.single.$1, _g1);
      expect(classes.planned.single.$2.plan, ClassPlan.cancelled);
      expect(classes.planned.single.$2.date, '2026-12-05');
      expect(find.text('اتلغت'), findsOneWidget);
      expect(launched, isEmpty);

      await tap(tester, 'coming:2026-12-05:17:00');
      await tap(tester, 'unplan');
      expect(classes.unplanned, [(_g1, '2026-12-05')]);
      expect(find.text('اتلغت'), findsNothing);
    });

    testWidgets('moved to another day and hour, and told to the group', (
      tester,
    ) async {
      await openAll(tester);
      await tap(tester, 'coming:2026-12-05:17:00');
      await tap(tester, 'plan:moved');
      // It starts from its own hour; only the day is left to say.
      expect(enabled(tester, 'savePlanAndTell'), isFalse);
      await tap(tester, 'near:2026-12-06');
      await tap(tester, 'hour:7');
      expect(find.text('الأحد 6 ديسمبر، 7:00 م'), findsOneWidget);
      await tester.enterText(box('planNote'), ' القاعة مش فاضية ');
      await tap(tester, 'savePlanAndTell');
      final c = classes.planned.single.$2;
      expect(c.newDate, '2026-12-06');
      expect(c.newTime, '19:00');
      expect(c.durationMinutes, isNull);
      expect(c.note, 'القاعة مش فاضية');
      expect(launched.single.host, 'wa.me');
      expect(
        launched.single.queryParameters['text'],
        contains('بقت يوم الأحد 6 ديسمبر الساعة 7:00 م'),
      );
      // Both its places are on the list.
      expect(find.byKey(const Key('coming:2026-12-05:17:00')), findsOneWidget);
      expect(find.byKey(const Key('coming:2026-12-06:19:00')), findsOneWidget);
    });

    testWidgets('another group at that hour is said, and does not stop it', (
      tester,
    ) async {
      await openAll(tester);
      await tap(tester, 'addClass');
      await tap(tester, 'near:2026-12-05');
      expect(find.byKey(const Key('busyWith')), findsOneWidget);
      expect(find.textContaining('تانية، 5:00 م'), findsOneWidget);
      expect(enabled(tester, 'savePlan'), isTrue);
      await tap(tester, 'hour:1');
      expect(find.byKey(const Key('busyWith')), findsNothing);
      await tap(tester, 'planLength:120');
      await tap(tester, 'savePlan');
      final c = classes.planned.single.$2;
      expect(
        (c.plan, c.date, c.newTime),
        (ClassPlan.extra, '2026-12-05', '13:00'),
      );
      expect(c.durationMinutes, 120);
    });

    testWidgets(
      'one more on a day whose class was cancelled moves that class',
      (tester) async {
        classes = FakeClassesAccess(
          initial: [classDay(_g1, '2026-12-05', plan: ClassPlan.cancelled)],
        );
        await openAll(tester);
        await tap(tester, 'addClass');
        await tap(tester, 'near:2026-12-05');
        await tap(tester, 'hour:9');
        await tap(tester, 'savePlan');
        final c = classes.planned.single.$2;
        expect(
          (c.plan, c.date, c.newDate, c.newTime),
          (ClassPlan.moved, '2026-12-05', '2026-12-05', '21:00'),
        );
      },
    );

    testWidgets('a day takes one extra class', (tester) async {
      classes = FakeClassesAccess(
        initial: [
          classDay(_g1, '2026-12-06', plan: ClassPlan.extra, newTime: '14:00'),
        ],
      );
      await openAll(tester);
      await tap(tester, 'addClass');
      await tap(tester, 'near:2026-12-06');
      expect(find.byKey(const Key('dayTaken')), findsOneWidget);
      expect(enabled(tester, 'savePlan'), isFalse);
      await tap(tester, 'near:2026-12-07');
      expect(enabled(tester, 'savePlan'), isTrue);
    });

    testWidgets('an extra class on another day leaves nothing behind', (
      tester,
    ) async {
      classes = FakeClassesAccess(
        initial: [
          classDay(_g1, '2026-12-06', plan: ClassPlan.extra, newTime: '14:00'),
        ],
      );
      await openAll(tester);
      await tap(tester, 'coming:2026-12-06:14:00');
      await tap(tester, 'near:2026-12-08');
      await tap(tester, 'savePlan');
      expect(classes.unplanned, [(_g1, '2026-12-06')]);
      expect(classes.planned.single.$2.date, '2026-12-08');
      expect(classes.entries, hasLength(1));
      // And it goes altogether from its own sheet.
      await tap(tester, 'coming:2026-12-08:14:00');
      await tap(tester, 'unplan');
      expect(classes.entries, isEmpty);
    });

    testWidgets('without edit_groups the classes are only read', (
      tester,
    ) async {
      await openAll(tester, role: 'assistant', perms: const ['view_groups']);
      expect(find.byKey(const Key('addClass')), findsNothing);
      await tap(tester, 'coming:2026-12-05:17:00');
      expect(find.byKey(const Key('savePlan')), findsNothing);
    });
  });

  group('what a class was about', () {
    late FakeAttendanceAccess attendance;

    Future<void> openRoll(
      WidgetTester tester, {
      String role = 'owner',
      List<String> perms = const [],
      String? date,
    }) async {
      tallScreen(tester);
      attendance = FakeAttendanceAccess(
        initial: [
          for (final s in [_s1, _s2])
            attendanceEntry(s, _g1, _today, AttendanceStatus.present),
        ],
      );
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs(role, perms)),
          RollCallPage(
            attendance: attendance,
            students: FakeStudentsAccess([
              for (final (id, name) in [(_s1, 'أحمد'), (_s2, 'منى')])
                StudentEntry(
                  StudentRow.fromJson(
                    studentJson(id, name: name, groupId: _g1),
                  ),
                  pending: false,
                ),
            ]),
            groups: _groups(),
            classes: classes,
            bank: FakeQuestionBankAccess(
              lessons: [
                lessonEntry('l1', name: 'الدوال'),
                lessonEntry('l2', name: 'المعادلات'),
              ],
            ),
            initialDate: date,
            launch: launch,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('asked once everybody is marked; a lesson in one tap', (
      tester,
    ) async {
      classes = FakeClassesAccess(
        initial: [classDay(_g1, '2026-11-28', topic: 'الدوال')],
      );
      await openRoll(tester);
      await tap(tester, 'openLog');
      expect(find.text('المرة اللي فاتت: الدوال'), findsOneWidget);
      expect(enabled(tester, 'saveLog'), isFalse);
      // The one after the last lesson comes first.
      expect(
        tester.getCenter(find.byKey(const Key('lesson:المعادلات'))).dx,
        greaterThan(
          tester.getCenter(find.byKey(const Key('lesson:الدوال'))).dx,
        ),
      );
      await tap(tester, 'lesson:المعادلات');
      await tap(tester, 'lesson:الدوال');
      expect(find.text('المعادلات، الدوال'), findsOneWidget);
      await tap(tester, 'lesson:الدوال');
      await tester.enterText(box('logHomework'), 'ص 40');
      await tester.pumpAndSettle();
      await tap(tester, 'saveLog');
      expect(classes.logged, [(_g1, _today, 'المعادلات', 'ص 40')]);
      expect(launched, isEmpty);
      // Written: the page shows it and the button is the scanner's again.
      expect(find.byKey(const Key('openLog')), findsNothing);
      expect(find.text('ص 40'), findsOneWidget);
    });

    testWidgets('written and sent to the group; corrected later', (
      tester,
    ) async {
      await openRoll(tester);
      await tap(tester, 'classLog');
      await tester.enterText(box('logHomework'), 'ص 40');
      await tester.pumpAndSettle();
      await tap(tester, 'saveLogAndTell');
      expect(
        launched.single.queryParameters['text'],
        'تالتة\nحصة الجمعة 4 ديسمبر\nالواجب: ص 40',
      );
      await tap(tester, 'classLog');
      // As it is, it can be sent again without a change.
      expect(enabled(tester, 'saveLog'), isFalse);
      expect(find.text('ابعت للجروب'), findsOneWidget);
      await tester.enterText(box('logHomework'), 'ص 41');
      await tester.pumpAndSettle();
      expect(find.text('احفظ وابعت للجروب'), findsOneWidget);
      await tap(tester, 'saveLog');
      expect(classes.logged.last.$4, 'ص 41');
    });

    testWidgets('WhatsApp that does not open is said; the text is kept', (
      tester,
    ) async {
      opens = false;
      await openRoll(tester);
      await tap(tester, 'classLog');
      await tester.enterText(box('logTopic'), 'الدوال');
      await tester.pumpAndSettle();
      await tap(tester, 'saveLogAndTell');
      expect(classes.logged, hasLength(1));
      expect(find.text('اتحفظ، بس واتساب مافتحش.'), findsOneWidget);
    });

    testWidgets('who may not write only reads', (tester) async {
      const perms = [
        'view_attendance',
        'mark_attendance',
        'view_groups',
        'view_students',
      ];
      await openRoll(tester, role: 'assistant', perms: perms);
      expect(find.byKey(const Key('openLog')), findsNothing);
      expect(find.textContaining('اتشرح'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      classes = FakeClassesAccess(
        initial: [classDay(_g1, _today, topic: 'الدوال')],
      );
      await openRoll(tester, role: 'assistant', perms: perms);
      expect(find.text('الدوال'), findsOneWidget);
      await tap(tester, 'classLog');
      expect(find.byKey(const Key('saveLog')), findsNothing);
    });

    testWidgets('a day whose class was moved away says so', (tester) async {
      classes = FakeClassesAccess(
        initial: [
          classDay(
            _g1,
            _today,
            plan: ClassPlan.moved,
            newDate: '2026-12-06',
            newTime: '18:30',
          ),
        ],
      );
      await openRoll(tester);
      expect(
        find.text('حصة اليوم ده اتنقلت ليوم الأحد 6 ديسمبر، 6:30 م.'),
        findsOneWidget,
      );
    });
  });

  group('the week', () {
    Future<void> openList(WidgetTester tester) async {
      tallScreen(tester);
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs('owner')),
          GroupsListPage(groups: _groups(), classes: classes),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('its changes are on it, and the next week is the usual one', (
      tester,
    ) async {
      classes = FakeClassesAccess(
        initial: [
          // Friday the 4th closes its week: the classes of the 5th are next week's.
          classDay(
            _g1,
            '2026-12-05',
            plan: ClassPlan.moved,
            newDate: '2026-12-04',
            newTime: '18:00',
          ),
          classDay(_g1, '2026-11-28', topic: 'الدوال'),
          classDay(_g1, '2026-11-21', topic: 'المعادلات'),
        ],
      );
      await openList(tester);
      expect(find.text('الأسبوع ده'), findsOneWidget);
      Finder blocks(String label) => find.bySemanticsLabel(label);
      expect(blocks('تالتة، الجمعة 6:00 م'), findsOneWidget);
      await tap(tester, 'nextWeek');
      expect(find.text('الأسبوع الجاي'), findsOneWidget);
      expect(blocks('تالتة، السبت 5:00 م، مفيش حصة'), findsOneWidget);
      expect(blocks('تانية، السبت 5:00 م'), findsOneWidget);
      await tap(tester, 'nextWeek');
      expect(find.text('12 ديسمبر لـ 18 ديسمبر'), findsOneWidget);
      expect(blocks('تالتة، السبت 5:00 م'), findsOneWidget);
      await tap(tester, 'weekLabel');
      expect(find.text('الأسبوع ده'), findsOneWidget);
      // Each group says where it stopped.
      expect(find.textContaining('وقفنا عند: الدوال'), findsOneWidget);
    });

    testWidgets('without a day it is the timetable itself', (tester) async {
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs('owner')),
          WeekTimetable(groups: [_group(_g1, 'تالتة')]),
        ),
      );
      expect(find.byKey(const Key('nextWeek')), findsNothing);
      expect(find.byKey(const Key('slot:0')), findsOneWidget);
    });
  });
}
