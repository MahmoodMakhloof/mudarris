import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/app/app.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/data/repos/groups_repository.dart';
import 'package:mudarris_teacher/data/repos/homework_repository.dart';
import 'package:mudarris_teacher/data/repos/students_repository.dart';
import 'package:mudarris_teacher/features/homework/homework_page.dart';
import 'package:mudarris_teacher/features/students/student_detail_page.dart';
import 'package:mudarris_teacher/features/students/student_tabs.dart';
import 'package:mudarris_teacher/features/students/tabs/homework_tab.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_classes.dart';
import '../../support/fake_groups.dart';
import '../../support/fake_homework.dart';
import '../../support/fake_students.dart';
import '../../support/fake_sync.dart';
import '../../support/pump_app.dart';

const _s1 = '00000000-0000-4000-8000-0000000000a1';
const _s2 = '00000000-0000-4000-8000-0000000000a2';
const _g1 = '00000000-0000-4000-8000-000000000001';
const _today = '2026-12-04';
const _g2 = '00000000-0000-4000-8000-000000000002';

Widget app(
  Widget page, {
  String role = 'owner',
  List<String> perms = const [],
}) => wrapApp(FakeAuthCubit(readyAs(role, perms)), page);

FakeStudentsAccess roster() => FakeStudentsAccess([
  StudentEntry(
    StudentRow.fromJson(
      studentJson(_s1, name: 'أحمد', groupId: _g1, cardCode: 'ABCD2345'),
    ),
    pending: false,
  ),
  StudentEntry(
    StudentRow.fromJson(
      studentJson(_s2, name: 'منى', groupId: _g1, cardCode: 'WXYZ2345'),
    ),
    pending: false,
  ),
]);

FakeGroupsAccess groups() => FakeGroupsAccess([
  GroupEntry(
    GroupRow.fromJson(groupJson(_g1, name: 'ثالثة ثانوي')),
    pending: false,
  ),
]);

void main() {
  group('homework page', () {
    late FakeHomeworkAccess hw;

    Future<void> open(
      WidgetTester tester, {
      String role = 'owner',
      List<String> perms = const [],
      String? initialDate,
      List<HomeworkEntry>? marks,
      FakeClassesAccess? classes,
      int extra = 0,
    }) async {
      tallScreen(tester);
      hw = FakeHomeworkAccess(initial: marks);
      await tester.pumpWidget(
        app(
          HomeworkPage(
            homework: hw,
            students: FakeStudentsAccess([
              ...await roster().watch().first,
              for (var i = 0; i < extra; i++)
                StudentEntry(
                  StudentRow.fromJson(
                    studentJson('extra-$i', name: 'طالب $i', groupId: _g1),
                  ),
                  pending: false,
                ),
            ]),
            groups: groups(),
            classes: classes,
            initialDate: initialDate,
          ),
          role: role,
          perms: perms,
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('lists the group and marks done, not done; tap again clears', (
      tester,
    ) async {
      await open(tester);
      expect(find.text('أحمد'), findsOneWidget);
      await tester.tap(find.byKey(const Key('mark:$_s1:done')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('mark:$_s2:not_done')));
      await tester.pumpAndSettle();
      expect(hw.marked, [
        (_s1, _g1, _today, HomeworkStatus.done),
        (_s2, _g1, _today, HomeworkStatus.notDone),
      ]);
      await tester.tap(find.byKey(const Key('mark:$_s1:done')));
      await tester.pumpAndSettle();
      expect(hw.cleared, [(_s1, _g1, _today)]);
    });

    testWidgets('everyone left in one tap, and back', (tester) async {
      await open(
        tester,
        marks: [homeworkEntry(_s1, _g1, _today, HomeworkStatus.late)],
      );
      expect(find.text('تسجيل الواجب، لسه طالب'), findsOneWidget);
      await tester.tap(find.byKey(const Key('restDid')));
      await tester.pumpAndSettle();
      // Only the unmarked student is touched; the late one stays late.
      expect(hw.marked, [(_s2, _g1, _today, HomeworkStatus.done)]);
      expect(find.text('تسجيل الواجب'), findsOneWidget);
      expect(find.byKey(const Key('restDid')), findsNothing);
      await tester.tap(find.text('تراجع'));
      await tester.pumpAndSettle();
      expect(hw.cleared, [(_s2, _g1, _today)]);
      expect(find.byKey(const Key('restDid')), findsOneWidget);
    });

    testWidgets('the rest did not, once some are marked done', (tester) async {
      await open(tester);
      // Nobody is marked: only the likely one, not everyone missed it.
      expect(find.byKey(const Key('restMissed')), findsNothing);
      await tester.tap(find.byKey(const Key('mark:$_s1:done')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('restMissed')));
      await tester.pumpAndSettle();
      expect(hw.marked.last, (_s2, _g1, _today, HomeworkStatus.notDone));
      // All marked: their parents are one tap away.
      expect(find.text('بلّغ أهل اللي ماعملوش (1)'), findsOneWidget);
    });

    testWidgets('what was asked for, and the next homework', (tester) async {
      final classes = FakeClassesAccess(
        initial: [
          classDay(_g1, '2026-11-28', homework: 'ص 40'),
          classDay(_g1, '2026-11-21', homework: 'ص 33'),
        ],
      );
      await open(tester, classes: classes);
      expect(find.text('المطلوب، من حصة السبت 28 نوفمبر'), findsOneWidget);
      expect(find.text('ص 40'), findsOneWidget);
      expect(find.text('ص 33'), findsNothing);
      await tester.tap(find.byKey(const Key('restDid')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('openLog')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('logHomework')),
          matching: find.byType(TextField),
        ),
        'ص 44',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('saveLog')));
      await tester.pumpAndSettle();
      expect(classes.logged, [(_g1, _today, '', 'ص 44')]);
      expect(find.byKey(const Key('openLog')), findsNothing);
    });

    testWidgets('tomorrow plus 1 is refused in the UI before enqueueing', (
      tester,
    ) async {
      await open(tester, initialDate: '2026-12-06');
      await tester.tap(find.byKey(const Key('mark:$_s1:done')));
      await tester.pumpAndSettle();
      expect(find.text('ماينفعش تسجّل ليوم بعد بكرة'), findsOneWidget);
      expect(hw.marked, isEmpty);
    });

    testWidgets('the next-day arrow stops at tomorrow', (tester) async {
      await open(tester);
      await tester.tap(find.byKey(const Key('nextDay')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('date:2026-12-05')), findsOneWidget);
      await tester.tap(find.byKey(const Key('nextDay')));
      await tester.pumpAndSettle();
      expect(find.text('ماينفعش تسجّل ليوم بعد بكرة'), findsOneWidget);
      expect(find.byKey(const Key('date:2026-12-05')), findsOneWidget);
      expect(hw.marked, isEmpty);
    });

    testWidgets('switching groups resets the roster and marks at once', (
      tester,
    ) async {
      tallScreen(tester);
      hw = FakeHomeworkAccess(
        initial: [homeworkEntry(_s1, _g1, _today, HomeworkStatus.done)],
      );
      final gate = Completer<void>();
      final two = FakeGroupsAccess([
        GroupEntry(
          GroupRow.fromJson(groupJson(_g1, name: 'ثالثة ثانوي')),
          pending: false,
        ),
        GroupEntry(
          GroupRow.fromJson(groupJson(_g2, name: 'أولى ثانوي')),
          pending: false,
        ),
      ]);
      await tester.pumpWidget(
        app(
          HomeworkPage(
            homework: hw,
            students: _SlowForGroup(roster(), _g2, gate.future),
            groups: two,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('أحمد'), findsOneWidget);
      await tester.tap(find.byKey(const Key('group:$_g2')));
      await tester.pump();
      // The new group's data has not arrived: nothing of the old group shows.
      expect(find.text('أحمد'), findsNothing);
      expect(find.byKey(const Key('restDid')), findsNothing);
      gate.complete();
      await tester.pumpAndSettle();
    });

    testWidgets('today is recomputed before each mark, not captured at open', (
      tester,
    ) async {
      await open(tester);
      hw.todayValue = '2026-12-05';
      await tester.tap(find.byKey(const Key('mark:$_s1:done')));
      await tester.pumpAndSettle();
      expect(hw.marked.single.$3, '2026-12-05');
      expect(find.byKey(const Key('date:2026-12-05')), findsOneWidget);
    });

    testWidgets('a past midnight makes the old tomorrow+1 refusal move too', (
      tester,
    ) async {
      await open(tester, initialDate: '2026-12-06');
      hw.todayValue = '2026-12-05';
      await tester.tap(find.byKey(const Key('mark:$_s1:done')));
      await tester.pumpAndSettle();
      expect(hw.marked.single.$3, '2026-12-06');
    });

    testWidgets('all four statuses can be marked, including late', (
      tester,
    ) async {
      await open(tester);
      for (final w in ['not_submitted', 'late']) {
        await tester.tap(find.byKey(Key('mark:$_s1:$w')));
        await tester.pumpAndSettle();
      }
      expect(hw.marked, [
        (_s1, _g1, _today, HomeworkStatus.notSubmitted),
        (_s1, _g1, _today, HomeworkStatus.late),
      ]);
      expect(find.byKey(const Key('mark:$_s1:not_done')), findsOneWidget);
    });

    testWidgets('search filters the roster by name', (tester) async {
      await open(tester);
      // A short list is looked through faster.
      expect(find.byKey(const Key('search')), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await open(tester, extra: 12);
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('search')),
          matching: find.byType(TextField),
        ),
        'منى',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('mark:$_s1:done')), findsNothing);
      expect(find.byKey(const Key('mark:$_s2:done')), findsOneWidget);
    });

    testWidgets('only active students are listed', (tester) async {
      tallScreen(tester);
      hw = FakeHomeworkAccess();
      final mixed = FakeStudentsAccess([
        StudentEntry(
          StudentRow.fromJson(studentJson(_s1, name: 'أحمد', groupId: _g1)),
          pending: false,
        ),
        StudentEntry(
          StudentRow.fromJson(
            studentJson(_s2, name: 'منى', groupId: _g1, status: 'inactive'),
          ),
          pending: false,
        ),
      ]);
      await tester.pumpWidget(
        app(HomeworkPage(homework: hw, students: mixed, groups: groups())),
      );
      await tester.pumpAndSettle();
      expect(find.text('أحمد'), findsOneWidget);
      expect(find.text('منى'), findsNothing);
    });

    testWidgets('a viewer sees the marks but has no buttons (fails closed)', (
      tester,
    ) async {
      await open(
        tester,
        role: 'assistant',
        perms: const ['view_homework', 'view_students', 'view_groups'],
        marks: [homeworkEntry(_s1, _g1, _today, HomeworkStatus.done)],
      );
      expect(find.text('أحمد'), findsOneWidget);
      expect(find.byKey(const Key('mark:$_s1:done')), findsNothing);
      expect(find.byKey(const Key('restDid')), findsNothing);
    });

    testWidgets('without view_homework the page shows nothing', (tester) async {
      await open(tester, role: 'cashier', perms: const ['collect_payments']);
      expect(find.text('أحمد'), findsNothing);
    });
  });

  group('student homework tab', () {
    StudentTabContext ctx(FakeHomeworkAccess a) => StudentTabContext(
      student: StudentRow.fromJson(studentJson(_s1, groupId: _g1)),
      students: roster(),
      homework: a,
    );

    testWidgets('shows the history with counts and marks today', (
      tester,
    ) async {
      tallScreen(tester);
      final a = FakeHomeworkAccess(
        initial: [
          homeworkEntry(_s1, _g1, '2026-12-01', HomeworkStatus.done),
          homeworkEntry(_s1, _g1, '2026-12-02', HomeworkStatus.notDone),
        ],
      );
      await tester.pumpWidget(
        app(Builder(builder: (c) => homeworkTab.builder(c, ctx(a)))),
      );
      await tester.pumpAndSettle();
      expect(find.text('الأربعاء 2 ديسمبر'), findsOneWidget);
      expect(find.byKey(const Key('count:not_done')), findsOneWidget);
      await tester.tap(find.byKey(const Key('today:late')));
      await tester.pumpAndSettle();
      expect(a.marked, [(_s1, _g1, _today, HomeworkStatus.late)]);
    });

    testWidgets('the host drops the tab without view_homework', (tester) async {
      await tester.pumpWidget(
        app(
          StudentDetailPage(
            students: roster(),
            studentId: _s1,
            tabs: kStudentTabs,
            homework: FakeHomeworkAccess(),
          ),
          role: 'assistant',
          perms: const ['view_students'],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('الواجب'), findsNothing);
    });

    testWidgets('the host shows the tab to a viewer', (tester) async {
      await tester.pumpWidget(
        app(
          StudentDetailPage(
            students: roster(),
            studentId: _s1,
            tabs: kStudentTabs,
            homework: FakeHomeworkAccess(),
          ),
          role: 'assistant',
          perms: const ['view_students', 'view_homework'],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('الواجب'), findsOneWidget);
    });
  });

  group('under the real router', () {
    testWidgets(
      '/more/homework opens the page, a nested path falls back to it',
      (tester) async {
        final auth = FakeAuthCubit(readyAs('owner'));
        final router = buildRouter(auth: auth);
        final sync = FakeSyncAccess()
          ..students = roster()
          ..groups = groups()
          ..homework = FakeHomeworkAccess();
        await tester.pumpWidget(
          TeacherApp(router: router, auth: auth, sync: sync),
        );
        await tester.pumpAndSettle();
        router.go('/more/homework');
        await tester.pumpAndSettle();
        expect(find.byType(HomeworkPage), findsOneWidget);
        await tester.tap(find.byKey(const Key('mark:$_s1:late')));
        await tester.pumpAndSettle();
        expect((sync.homework! as FakeHomeworkAccess).marked, hasLength(1));
        router.go('/more/homework/nonsense');
        await tester.pumpAndSettle();
        expect(find.byType(HomeworkPage), findsOneWidget);
      },
    );

    testWidgets('the More page lists the homework entry for a viewer only', (
      tester,
    ) async {
      for (final (perms, shown) in [
        (['view_homework'], true),
        (['view_attendance'], false),
      ]) {
        final auth = FakeAuthCubit(readyAs('assistant', perms));
        final router = buildRouter(auth: auth);
        await tester.pumpWidget(TeacherApp(router: router, auth: auth));
        await tester.pumpAndSettle();
        router.go('/more');
        await tester.pumpAndSettle();
        expect(find.text('الواجب'), shown ? findsOneWidget : findsNothing);
      }
    });
  });
}

/// Students of [slowGroup] arrive only when [gate] completes.
class _SlowForGroup extends FakeStudentsAccess {
  _SlowForGroup(FakeStudentsAccess base, this.slowGroup, this.gate)
    : super(base.entries);

  final String slowGroup;
  final Future<void> gate;

  @override
  Stream<List<StudentEntry>> watch({
    String? groupId,
    String query = '',
    StudentStatus? status,
  }) async* {
    if (groupId == slowGroup) await gate;
    yield* super.watch(groupId: groupId, query: query, status: status);
  }
}
