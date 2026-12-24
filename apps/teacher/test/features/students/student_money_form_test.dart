import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/repos/students_repository.dart';
import 'package:mudarris_teacher/data/sync/outbox.dart';
import 'package:mudarris_teacher/features/students/student_form_page.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_groups.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_students.dart';
import '../../support/ffi_db_opener.dart';
import '../../support/pump_app.dart';

const _id = '00000000-0000-4000-8000-0000000000a1';

final _reasons = [
  {'key': 'orphan', 'label': 'يتيم'},
  {'key': 'poor', 'label': 'حالة خاصة'},
];

Widget app(
  Widget page, {
  String role = 'owner',
  List<String> perms = const [],
}) => wrapApp(FakeAuthCubit(readyAs(role, perms)), page);

Finder field(String key) =>
    find.descendant(of: find.byKey(Key(key)), matching: find.byType(TextField));

StudentEntry entry(Map<String, dynamic> extra) => StudentEntry(
  StudentRow.fromJson({...studentJson(_id), ...extra}),
  pending: false,
);

void main() {
  late FakeStudentsAccess students;
  late FakeProfileAccess profile;

  Future<void> create(
    WidgetTester tester, {
    List<Map<String, String>>? reasons,
    String role = 'owner',
    List<String> perms = const [],
  }) async {
    tallScreen(tester);
    students = FakeStudentsAccess();
    profile = FakeProfileAccess(profileJson(reasons: reasons ?? _reasons));
    await tester.pumpWidget(
      app(
        StudentFormPage(
          students: students,
          groups: FakeGroupsAccess(),
          profile: profile,
        ),
        role: role,
        perms: perms,
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(field('name'), 'منى');
    await tester.tap(find.byKey(const Key('formMore')));
    await tester.pumpAndSettle();
  }

  Future<void> edit(
    WidgetTester tester,
    Map<String, dynamic> extra, {
    List<Map<String, String>>? reasons,
  }) async {
    tallScreen(tester);
    students = FakeStudentsAccess([entry(extra)]);
    await tester.pumpWidget(
      app(
        StudentFormPage(
          students: students,
          groups: FakeGroupsAccess(),
          profile: FakeProfileAccess(profileJson(reasons: reasons ?? _reasons)),
          studentId: _id,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('save')));
    await tester.pumpAndSettle();
  }

  group('create form: discount', () {
    testWidgets('a custom percent discount with Arabic digits', (tester) async {
      await create(tester);
      await tester.tap(find.byKey(const Key('discount:custom')));
      await tester.pumpAndSettle();
      await tester.enterText(field('discountValue'), '٢٥');
      await save(tester);
      final d = students.created.single;
      expect(d.discountType, 'custom');
      expect(d.discountValue, const Money(2500));
      expect(d.discountIsPercent, isTrue);
      expect(d.exemptionReason, isNull);
    });

    testWidgets('a percent over 100 is refused with its message', (
      tester,
    ) async {
      await create(tester);
      await tester.tap(find.byKey(const Key('discount:custom')));
      await tester.pumpAndSettle();
      await tester.enterText(field('discountValue'), '150');
      await save(tester);
      expect(find.text('النسبة مبتزيدش عن 100'), findsOneWidget);
      expect(students.created, isEmpty);
    });

    testWidgets('a fixed amount may exceed 100', (tester) async {
      await create(tester);
      await tester.tap(find.byKey(const Key('discount:custom')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('isPercent:false')));
      await tester.pumpAndSettle();
      await tester.enterText(field('discountValue'), '150٫5');
      await save(tester);
      final d = students.created.single;
      expect(d.discountValue, const Money(15050));
      expect(d.discountIsPercent, isFalse);
    });

    testWidgets('a decimal comma and junk are refused', (tester) async {
      await create(tester);
      await tester.tap(find.byKey(const Key('discount:custom')));
      await tester.pumpAndSettle();
      for (final bad in ['10,5', 'abc', '-5']) {
        await tester.enterText(field('discountValue'), bad);
        await save(tester);
        expect(
          find.text(kAmountInvalidMessageForTest),
          findsOneWidget,
          reason: bad,
        );
      }
      expect(students.created, isEmpty);
    });

    testWidgets('free needs a reason from the profile list', (tester) async {
      await create(tester);
      await tester.tap(find.byKey(const Key('discount:free')));
      await tester.pumpAndSettle();
      await save(tester);
      expect(find.byKey(const Key('exemptionError')), findsOneWidget);
      expect(students.created, isEmpty);
      await tester.tap(find.byKey(const Key('reason:orphan')));
      await tester.pumpAndSettle();
      await save(tester);
      final d = students.created.single;
      expect(d.discountType, 'free');
      expect(d.exemptionReason, 'orphan');
    });

    testWidgets('with no reasons, one who cannot add any is told', (
      tester,
    ) async {
      await create(
        tester,
        reasons: const [],
        role: 'assistant',
        perms: const ['view_students', 'edit_students'],
      );
      await tester.tap(find.byKey(const Key('discount:free')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('noReasons')), findsOneWidget);
      expect(find.byKey(const Key('newReason')), findsNothing);
      await save(tester);
      expect(students.created, isEmpty);
    });

    testWidgets('a reason that is missing is added without leaving the form', (
      tester,
    ) async {
      await create(tester);
      await tester.tap(find.byKey(const Key('discount:free')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('newReason')));
      await tester.pumpAndSettle();
      // One he has already is not offered, and not taken twice.
      expect(find.byKey(const Key('usual:يتيم')), findsNothing);
      await tester.enterText(field('reasonInput'), 'يتيم');
      await tester.tap(find.byKey(const Key('addReason')));
      await tester.pumpAndSettle();
      expect(find.text('السبب ده موجود قبل كده'), findsOneWidget);
      expect(profile.patches, isEmpty);

      await tester.tap(find.byKey(const Key('usual:متفوق')));
      await tester.pumpAndSettle();
      expect(profile.patches.single, {
        'exemptionReasons': [
          ..._reasons,
          {'key': 'reason_1', 'label': 'متفوق'},
        ],
      });
      expect(
        tester
            .widget<ChoiceChip>(find.byKey(const Key('reason:reason_1')))
            .selected,
        isTrue,
      );
      await save(tester);
      expect(students.created.single.exemptionReason, 'reason_1');
      expect(students.created.single.name, 'منى');
    });

    testWidgets('sibling discount and none', (tester) async {
      await create(tester);
      await tester.tap(find.byKey(const Key('discount:sibling')));
      await tester.pumpAndSettle();
      await save(tester);
      expect(students.created.single.discountType, 'sibling');
    });

    testWidgets('no discount sends nothing about discounts', (tester) async {
      await create(tester);
      await save(tester);
      final d = students.created.single;
      expect(d.discountType, isNull);
      expect(d.discountValue, isNull);
      expect(d.isPrivate, isNull);
    });
  });

  group('create form: private student', () {
    testWidgets('fee and schedule are sent; a bad fee is refused', (
      tester,
    ) async {
      await create(tester);
      await tester.tap(find.byKey(const Key('isPrivate')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('slotDay:monday')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('hour:5')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('minute:30')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('saveSlot')));
      await tester.pumpAndSettle();
      // a bad fee
      await tester.enterText(field('customMonthlyFee'), '12,5');
      await save(tester);
      expect(students.created, isEmpty);
      await tester.enterText(field('customMonthlyFee'), '٤٠٠');
      await save(tester);
      final d = students.created.single;
      expect(d.isPrivate, isTrue);
      expect(d.customMonthlyFee, const Money(40000));
      expect(d.privateSchedule!.single.day, 'monday');
      expect(d.privateSchedule!.single.time, '17:30');
      expect(d.privateSchedule!.single.durationMinutes, 60);
    });
  });

  group('edit form', () {
    testWidgets('moving from free to none clears the reason', (tester) async {
      await edit(tester, {'discountType': 'free', 'exemptionReason': 'orphan'});
      expect(
        tester
            .widget<ChoiceChip>(find.byKey(const Key('discount:free')))
            .selected,
        isTrue,
      );
      await tester.tap(find.byKey(const Key('discount:none')));
      await tester.pumpAndSettle();
      await save(tester);
      final (id, fields) = students.patches.single;
      expect(id, _id);
      expect(fields, {'discountType': 'none', 'exemptionReason': null});
    });

    testWidgets('nothing changed sends no patch', (tester) async {
      await edit(tester, {
        'discountType': 'custom',
        'discountValue': '25.00',
        'discountIsPercent': true,
      });
      await save(tester);
      expect(students.patches, isEmpty);
    });

    testWidgets('only the changed money fields are sent', (tester) async {
      await edit(tester, {
        'discountType': 'custom',
        'discountValue': '25.00',
        'discountIsPercent': true,
      });
      await tester.enterText(field('discountValue'), '30');
      await save(tester);
      expect(students.patches.single.$2, {'discountValue': const Money(3000)});
    });

    testWidgets('the exemption keys of the profile are passed to patch', (
      tester,
    ) async {
      await edit(tester, {'discountType': 'none'});
      await tester.tap(find.byKey(const Key('discount:free')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('reason:poor')));
      await tester.pumpAndSettle();
      await save(tester);
      expect(students.patches.single.$2, {
        'discountType': 'free',
        'exemptionReason': 'poor',
      });
      expect(students.patchKeys.single, {'orphan', 'poor'});
    });

    testWidgets('a private student keeps and edits the schedule', (
      tester,
    ) async {
      await edit(tester, {
        'isPrivate': true,
        'customMonthlyFee': '400.00',
        'privateSchedule': [
          {'day': 'saturday', 'time': '17:00', 'durationMinutes': 60},
        ],
      });
      expect(find.text('السبت 5:00 م'), findsOneWidget);
      await tester.tap(find.byKey(const Key('slot:0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('removeSlot')));
      await tester.pumpAndSettle();
      await save(tester);
      expect(students.patches.single.$2, {'privateSchedule': null});
    });
  });

  testWidgets('end to end: the strict student.patch payload', (tester) async {
    tallScreen(tester);
    await tester.runAsync(() async {
      final db = await FfiDbOpener().open('t1');
      final outbox = Outbox(db);
      final repo = StudentsRepository(db: db, outbox: outbox);
      final id = await repo.create(const StudentDraft(name: 'منى'));
      await tester.pumpWidget(
        app(
          StudentFormPage(
            students: repo,
            groups: FakeGroupsAccess(),
            profile: FakeProfileAccess(profileJson(reasons: _reasons)),
            studentId: id,
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await tester.pump();
      await tester.tap(find.byKey(const Key('discount:custom')));
      await tester.pump();
      await tester.enterText(field('discountValue'), '١٢٫٥');
      await tester.tap(find.byKey(const Key('isPercent:true')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('save')));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final p = (await outbox.pending()).last.payloadMap;
      expect(p['id'], id);
      expect(p['fields'], {'discountType': 'custom', 'discountValue': '12.50'});
      await db.close();
    });
  });
}

const kAmountInvalidMessageForTest =
    'اكتب مبلغ صحيح بالجنيه، ورقمين بعد العلامة على الأكتر';
