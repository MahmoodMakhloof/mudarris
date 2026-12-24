import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/repos/attendance_repository.dart';
import 'package:mudarris_teacher/data/repos/classes_repository.dart';
import 'package:mudarris_teacher/data/repos/groups_repository.dart';
import 'package:mudarris_teacher/data/repos/students_repository.dart';
import 'package:mudarris_teacher/features/attendance/host_group.dart';
import 'package:mudarris_teacher/features/attendance/roll_call_page.dart';
import 'package:mudarris_teacher/features/attendance/scan_page.dart';
import 'package:mudarris_teacher/features/homework/homework_page.dart';
import 'package:mudarris_teacher/features/students/student_tabs.dart';
import 'package:mudarris_teacher/features/students/tabs/attendance_tab.dart';

import '../../support/fake_attendance.dart';
import '../../support/fake_auth_cubit.dart';
import '../../support/fake_classes.dart';
import '../../support/fake_groups.dart';
import '../../support/fake_homework.dart';
import '../../support/fake_students.dart';
import '../../support/pump_app.dart';

/// A student who comes to another group's class in place of his own: at the door, in the roll call, and in his record.
String _id(int n) => '00000000-0000-4000-8000-${n.toString().padLeft(12, '0')}';

final _sat = _id(1), _sun = _id(2), _sunLate = _id(3), _other = _id(4);
final _ali = _id(11), _mona = _id(12), _omar = _id(13);

/// A Sunday.
const _today = '2026-12-06';

GroupRow _group(
  String id,
  String name,
  List<(String day, String time)> week, {
  String grade = '3rd_secondary',
  String subject = 'math',
}) => GroupRow.fromJson({
  ...groupJson(id, name: name),
  'gradeYear': grade,
  'subject': subject,
  'schedule': [
    for (final (d, t) in week) {'day': d, 'time': t, 'durationMinutes': 90},
  ],
});

final _groups = [
  _group(_sat, 'السبت 5', const [('saturday', '17:00'), ('tuesday', '17:00')]),
  _group(_sun, 'الأحد 5', const [('sunday', '17:00')]),
  _group(_sunLate, 'الأحد 7', const [('sunday', '19:00')]),
  _group(_other, 'تانية ثانوي', const [
    ('sunday', '17:00'),
  ], grade: '2nd_secondary'),
];

StudentRow _student(String id, String name, String? group, String card) =>
    StudentRow.fromJson(
      studentJson(id, name: name, groupId: group, cardCode: card),
    );

final _students = [
  _student(_ali, 'علي حسن', _sat, 'ABCD2345'),
  _student(_mona, 'منى سعيد', _sun, 'WXYZ2345'),
  _student(_omar, 'عمر سعيد', _other, 'QRST2345'),
];

({String date, int minute}) _at(int hour, [int minute = 0]) =>
    (date: _today, minute: hour * 60 + minute);

void main() {
  group('whose class he came to', () {
    ({GroupRow? host, GroupRow? own}) of(
      StudentRow s,
      ({String date, int minute}) now, {
      String? from,
      List<ClassDayEntry> changes = const [],
      List<GroupRow>? groups,
    }) => hostOf(
      s,
      groups: groups ?? _groups,
      changes: changes,
      now: now,
      openedFrom: from,
    );
    final ali = _students[0], mona = _students[1];

    test('his own while it is on, from well before it to just after', () {
      for (final now in [_at(15, 45), _at(17), _at(18, 40)]) {
        final r = of(mona, now);
        expect(r.host, isNull, reason: '$now');
        expect(r.own, isNull, reason: '$now');
      }
    });

    test('the one of his year and subject that is on, the nearest of two', () {
      expect(of(ali, _at(16, 50)).host?.id, _sun);
      expect(of(ali, _at(18, 50)).host?.id, _sunLate);
      expect(of(ali, _at(16, 50)).own?.id, _sat);
    });

    test(
      'the roll call the scanner was opened from wins over a nearer one',
      () {
        expect(of(ali, _at(18, 40), from: _sun).host?.id, _sun);
        // His own roll call: he is with his group, whatever the hour.
        final r = of(ali, _at(16, 50), from: _sat);
        expect((r.host, r.own), (null, null));
      },
    );

    test('none is on: his own, and it is worth asking', () {
      final r = of(ali, _at(11));
      expect(r.host, isNull);
      expect(r.own?.id, _sat);
    });

    test('another year or subject is never a guess', () {
      final others = [
        _groups[0],
        _groups[3],
        _group(_id(5), 'فيزياء', const [('sunday', '17:00')], subject: 'phys'),
      ];
      expect(of(ali, _at(17), groups: others).host, isNull);
    });

    test('a group without a timetable keeps its students', () {
      final r = of(
        ali,
        _at(17),
        from: _sun,
        groups: [_group(_sat, 'السبت', const []), _groups[1]],
      );
      expect((r.host, r.own), (null, null));
    });

    test('a class moved to today is held today, a cancelled one is not', () {
      final moved = classDay(
        _sat,
        '2026-12-05',
        plan: ClassPlan.moved,
        newDate: _today,
        newTime: '17:00',
      );
      expect(of(ali, _at(17), changes: [moved]).own, isNull);
      final off = classDay(_sun, _today, plan: ClassPlan.cancelled);
      expect(of(ali, _at(18)).host?.id, _sun);
      expect(of(ali, _at(18), changes: [off]).host?.id, _sunLate);
    });
  });

  group('at the door', () {
    late FakeQrScanner scanner;
    late FakeAttendanceAccess attendance;

    Future<void> open(
      WidgetTester t, {
      int hour = 17,
      String? from,
      List<AttendanceEntry> marks = const [],
    }) async {
      tallScreen(t);
      scanner = FakeQrScanner();
      attendance = FakeAttendanceAccess(todayValue: _today, initial: marks);
      final students = FakeStudentsAccess([
        for (final s in _students) StudentEntry(s, pending: false),
      ]);
      await t.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs('owner')),
          ScanPage(
            attendance: attendance,
            resolver: ScanResolver(students),
            scannerFactory: () => scanner,
            students: students,
            groups: FakeGroupsAccess([
              for (final g in _groups) GroupEntry(g, pending: false),
            ]),
            classes: FakeClassesAccess(todayValue: _today)
              ..minuteValue = hour * 60,
            fromGroupId: from,
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    testWidgets('he is marked with the class he came to, and it says so', (
      t,
    ) async {
      await open(t);
      scanner.scan('ABCD2345');
      await t.pumpAndSettle();
      expect(attendance.marked, [
        (_ali, _sun, _today, AttendanceStatus.present),
      ]);
      expect(find.text('حضر مع: الأحد 5'), findsOneWidget);
      expect(find.text('مجموعته: السبت 5'), findsOneWidget);
    });

    testWidgets('one of the class itself has nothing more to say', (t) async {
      await open(t);
      scanner.scan('WXYZ2345');
      await t.pumpAndSettle();
      expect(attendance.marked.single.$2, _sun);
      expect(find.byKey(const Key('scanHost')), findsNothing);
    });

    testWidgets('a wrong guess is put right in two taps', (t) async {
      await open(t);
      scanner.scan('ABCD2345');
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('moveScan')));
      await t.pumpAndSettle();
      // His own first, then today's by their hour; another year is not offered.
      expect(find.text('مجموعته'), findsOneWidget);
      expect(find.text('حصتها النهارده 5:00 م'), findsOneWidget);
      expect(find.byKey(Key('host:$_other')), findsNothing);
      await t.tap(find.byKey(Key('host:$_sunLate')));
      await t.pumpAndSettle();
      expect(attendance.entries.single.row.groupId, _sunLate);
      expect(find.text('حضر مع: الأحد 7'), findsOneWidget);
    });

    testWidgets('a class that is not on is asked about, not guessed', (
      t,
    ) async {
      await open(t, hour: 11);
      scanner.scan('ABCD2345');
      await t.pumpAndSettle();
      expect(attendance.marked.single.$2, _sat);
      expect(find.text('مجموعته مالهاش حصة دلوقتي'), findsOneWidget);
      await t.tap(find.text('حضر مع مين؟'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(Key('host:$_sun')));
      await t.pumpAndSettle();
      expect(attendance.entries.single.row.groupId, _sun);
    });

    testWidgets('moving the mark gives the first class back what it said', (
      t,
    ) async {
      await open(
        t,
        hour: 11,
        marks: [attendanceEntry(_ali, _sat, _today, AttendanceStatus.absent)],
      );
      scanner.scan('ABCD2345');
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('moveScan')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(Key('host:$_sun')));
      await t.pumpAndSettle();
      expect(
        {for (final e in attendance.entries) e.row.groupId: e.row.status},
        {_sat: AttendanceStatus.absent, _sun: AttendanceStatus.present},
      );
    });
  });

  group('in the roll call', () {
    late FakeAttendanceAccess attendance;

    Future<void> open(
      WidgetTester t, {
      String on = '',
      List<AttendanceEntry> marks = const [],
      Map<String, AttendanceRow> madeUp = const {},
      List<String>? perms,
    }) async {
      tallScreen(t);
      attendance = FakeAttendanceAccess(todayValue: _today, initial: marks)
        ..madeUp = madeUp;
      await t.pumpWidget(
        wrapApp(
          FakeAuthCubit(
            readyAs(perms == null ? 'owner' : 'assistant', perms ?? const []),
          ),
          RollCallPage(
            attendance: attendance,
            students: FakeStudentsAccess([
              for (final s in _students) StudentEntry(s, pending: false),
            ]),
            groups: FakeGroupsAccess([
              for (final g in _groups) GroupEntry(g, pending: false),
            ]),
            initialGroupId: on.isEmpty ? _sun : on,
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    testWidgets('whoever came from another group is listed with where from', (
      t,
    ) async {
      await open(
        t,
        marks: [attendanceEntry(_ali, _sun, _today, AttendanceStatus.present)],
      );
      expect(find.text('علي حسن'), findsOneWidget);
      expect(find.text('من السبت 5'), findsOneWidget);
      // He is no one of the group's own: one is still to be marked, and it is not him.
      expect(find.text('الكل حاضر'), findsOneWidget);
      // The same tap that takes any mark back.
      await t.tap(find.byKey(Key('mark:$_ali:present')));
      await t.pumpAndSettle();
      expect(find.text('علي حسن'), findsNothing);
    });

    testWidgets('he is found by name and marked present', (t) async {
      await open(t);
      await t.tap(find.byKey(const Key('addGuest')));
      await t.pumpAndSettle();
      await t.enterText(
        find.descendant(
          of: find.byKey(const Key('guestSearch')),
          matching: find.byType(TextField),
        ),
        'سعيد',
      );
      await t.pumpAndSettle();
      // Not the group's own Mona.
      expect(find.byKey(Key('guest:$_mona')), findsNothing);
      expect(find.byKey(Key('guest:$_omar')), findsOneWidget);
      await t.enterText(
        find.descendant(
          of: find.byKey(const Key('guestSearch')),
          matching: find.byType(TextField),
        ),
        'على',
      );
      await t.pumpAndSettle();
      await t.tap(find.byKey(Key('guest:$_ali')));
      await t.pumpAndSettle();
      expect(attendance.marked, [
        (_ali, _sun, _today, AttendanceStatus.present),
      ]);
      expect(find.text('من السبت 5'), findsOneWidget);
    });

    testWidgets('who made this class up already is not waited for', (t) async {
      await open(
        t,
        on: _sat,
        madeUp: {
          _ali: attendanceEntry(
            _ali,
            _sun,
            '2026-12-04',
            AttendanceStatus.present,
          ).row,
        },
      );
      expect(find.text('حضر الجمعة مع الأحد 5'), findsOneWidget);
      // The only student of the group: nobody is left to mark, and no parent is told he did not come.
      expect(find.byKey(const Key('restPresent')), findsNothing);
      // He came to both after all.
      await t.tap(find.byKey(Key('mark:$_ali:present')));
      await t.pumpAndSettle();
      expect(find.text('حضر الجمعة مع الأحد 5'), findsNothing);
    });

    testWidgets('who may only look is offered nothing', (t) async {
      await open(
        t,
        perms: const ['view_attendance', 'view_students', 'view_groups'],
        marks: [attendanceEntry(_ali, _sun, _today, AttendanceStatus.present)],
      );
      expect(find.text('من السبت 5'), findsOneWidget);
      expect(find.byKey(const Key('addGuest')), findsNothing);
    });
  });

  testWidgets('the homework page has whoever came to the class too', (t) async {
    tallScreen(t);
    final homework = FakeHomeworkAccess(todayValue: _today);
    await t.pumpWidget(
      wrapApp(
        FakeAuthCubit(readyAs('owner')),
        HomeworkPage(
          homework: homework,
          attendance: FakeAttendanceAccess(
            todayValue: _today,
            initial: [
              attendanceEntry(_ali, _sun, _today, AttendanceStatus.present),
              attendanceEntry(_omar, _sun, _today, AttendanceStatus.absent),
            ],
          ),
          students: FakeStudentsAccess([
            for (final s in _students) StudentEntry(s, pending: false),
          ]),
          groups: FakeGroupsAccess([
            for (final g in _groups) GroupEntry(g, pending: false),
          ]),
          initialGroupId: _sun,
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('من السبت 5'), findsOneWidget);
    expect(find.text('عمر سعيد'), findsNothing);
    await t.tap(find.byKey(Key('mark:$_ali:done')));
    await t.pumpAndSettle();
    expect(homework.marked, [(_ali, _sun, _today, HomeworkStatus.done)]);
  });

  group('in his record', () {
    AttendanceRow row(String group, String date, AttendanceStatus s) =>
        attendanceEntry(_ali, group, date, s).row;
    final names = {for (final g in _groups) g.id: g};

    test('a missed class says which one made it up, each once', () {
      final missed = row(_sat, '2026-12-05', AttendanceStatus.absent);
      final again = row(_sat, '2026-12-08', AttendanceStatus.absent);
      final came = row(_sun, '2026-12-06', AttendanceStatus.late);
      expect(besideHisGroup([again, came, missed], own: _sat, groups: names), {
        came.id: 'مع الأحد 5',
        missed.id: 'عوّضها الأحد مع الأحد 5',
      });
    });

    test(
      'a class of the week after, or one he missed too, makes up nothing',
      () {
        final missed = row(_sat, '2026-12-05', AttendanceStatus.absent);
        final late = row(_sun, '2026-12-13', AttendanceStatus.present);
        final away = row(_sun, '2026-12-06', AttendanceStatus.absent);
        final said = besideHisGroup(
          [late, away, missed],
          own: _sat,
          groups: names,
        );
        expect(said.containsKey(missed.id), isFalse);
        expect(said[late.id], 'مع الأحد 5');
      },
    );

    testWidgets('the tab shows it', (t) async {
      tallScreen(t);
      final ctx = StudentTabContext(
        student: _students[0],
        students: FakeStudentsAccess(),
        groups: FakeGroupsAccess([
          for (final g in _groups) GroupEntry(g, pending: false),
        ]),
        attendance: FakeAttendanceAccess(
          initial: [
            attendanceEntry(_ali, _sat, '2026-12-05', AttendanceStatus.absent),
            attendanceEntry(_ali, _sun, _today, AttendanceStatus.present),
          ],
        ),
      );
      await t.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs('owner')),
          Builder(builder: (c) => attendanceTab.builder(c, ctx)),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('عوّضها الأحد مع الأحد 5'), findsOneWidget);
      expect(find.text('مع الأحد 5'), findsOneWidget);
    });
  });
}
