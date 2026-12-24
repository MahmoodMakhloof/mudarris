import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/data/repos/classes_repository.dart';
import 'package:mudarris_teacher/data/repos/expenses_repository.dart';
import 'package:mudarris_teacher/data/repos/session_support.dart'
    show SessionDateTooFar;
import 'package:mudarris_teacher/data/sync/command_specs.dart';
import 'package:mudarris_teacher/data/sync/outbox.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../support/eventually.dart';
import '../../support/fake_profile.dart';
import '../../support/ffi_db_opener.dart';

const _g1 = '00000000-0000-4000-8000-000000000001';
const _g2 = '00000000-0000-4000-8000-000000000002';

/// 23:30 UTC on 3 Dec = 01:30 on 4 Dec in Cairo (UTC+2 in winter).
final _now = DateTime.utc(2026, 12, 3, 23, 30);

void main() {
  late Database db;
  late Outbox outbox;
  late ClassesRepository repo;
  late ExpensesRepository expenses;

  setUp(() async {
    db = await FfiDbOpener().open('t1');
    outbox = Outbox(db);
    final profile = FakeProfileAccess(profileJson());
    repo = ClassesRepository(
      db: db,
      outbox: outbox,
      profile: profile,
      now: () => _now,
    );
    expenses = ExpensesRepository(
      db: db,
      outbox: outbox,
      profile: profile,
      now: () => _now,
    );
  });
  tearDown(() => db.close());

  Future<void> seed(String entity, Map<String, dynamic> data) async {
    final spec = feedTableFor(entity)!;
    await db.insert(spec.table, spec.toRow(data['id'] as String, data));
  }

  Map<String, dynamic> serverDay(String date, Map<String, dynamic> fields) => {
    'id': classDayId(_g1, date),
    'groupId': _g1,
    'date': date,
    'topic': null,
    'homework': null,
    'plan': null,
    'newDate': null,
    'newTime': null,
    'durationMinutes': null,
    'note': null,
    'updatedBy': 'u9',
    ...fields,
  };

  Future<List<ClassDayEntry>> days([String g = _g1]) =>
      repo.watchGroup(g).first;

  test('commands are registered with Arabic labels and their permissions', () {
    expect(kCommandSpecs['class.log']!.permission, 'mark_homework');
    expect(kCommandSpecs['class.plan']!.permission, 'edit_groups');
    expect(kCommandSpecs['expense.save']!.permission, 'view_reports');
    expect(kCommandSpecs['expense.delete']!.permission, 'view_reports');
    for (final t in [
      'class.log',
      'class.plan',
      'expense.save',
      'expense.delete',
    ]) {
      expect(kCommandSpecs[t]!.labelAr, matches(RegExp('[ء-ي]')));
    }
  });

  group('classes', () {
    test(
      'what was taught and the homework: shown at once, sent trimmed',
      () async {
        await repo.log(
          groupId: _g1,
          date: '2026-12-04',
          topic: ' المعادلات ',
          homework: 'ص 40\nمن 1 لـ10',
        );
        final sent = (await outbox.pending()).single;
        expect(sent.type, 'class.log');
        expect(sent.payloadMap, {
          'groupId': _g1,
          'date': '2026-12-04',
          'topic': 'المعادلات',
          'homework': 'ص 40\nمن 1 لـ10',
        });
        final e = (await days()).single;
        expect(e.pending, isTrue);
        expect(e.row.id, classDayId(_g1, '2026-12-04'));
        expect(e.row.topic, 'المعادلات');
        expect(e.row.change, isNull);
        expect(await days(_g2), isEmpty);
      },
    );

    test('a blank text clears it, and a day that says nothing goes', () async {
      await seed(
        'class_days',
        serverDay('2026-12-04', {'topic': 'س', 'homework': 'ص 1'}),
      );
      await repo.log(
        groupId: _g1,
        date: '2026-12-04',
        topic: '',
        homework: 'ص 1',
      );
      final e = (await days()).single;
      expect(e.row.topic, isNull);
      // Confirmed before, confirmed still: the feed corrects it either way.
      expect(e.pending, isFalse);
      expect(e.row.updatedBy, 'u9');
      await repo.log(
        groupId: _g1,
        date: '2026-12-04',
        topic: ' ',
        homework: ' ',
      );
      expect(await days(), isEmpty);
      expect((await outbox.pending()).last.payloadMap['topic'], isNull);
    });

    test('the log and the change of one day do not touch each other', () async {
      await repo.log(
        groupId: _g1,
        date: '2026-12-04',
        topic: 'س',
        homework: '',
      );
      await repo.plan(
        _g1,
        const ClassChange(
          date: '2026-12-04',
          plan: ClassPlan.moved,
          newDate: '2026-12-06',
          newTime: '18:30',
          note: ' القاعة مقفولة ',
        ),
      );
      var row = (await days()).single.row;
      expect(row.topic, 'س');
      expect(row.change!.heldOn, '2026-12-06');
      expect(row.change!.note, 'القاعة مقفولة');
      // Another plan is another whole plan: nothing of the first is left.
      await repo.plan(
        _g1,
        const ClassChange(date: '2026-12-04', plan: ClassPlan.cancelled),
      );
      row = (await days()).single.row;
      expect(row.change!.plan, ClassPlan.cancelled);
      expect(row.change!.newDate, isNull);
      expect(row.change!.note, isNull);
      await repo.unplan(_g1, '2026-12-04');
      row = (await days()).single.row;
      expect(row.change, isNull);
      expect(row.topic, 'س');
      expect([for (final c in await outbox.pending()) c.payloadMap].last, {
        'groupId': _g1,
        'date': '2026-12-04',
        'plan': null,
      });
    });

    test('what the server would refuse is not sent', () async {
      await expectLater(
        repo.log(groupId: _g1, date: '2026-12-06', topic: 'س', homework: ''),
        throwsA(isA<SessionDateTooFar>()),
      );
      await expectLater(
        repo.log(
          groupId: _g1,
          date: '2026-12-04',
          topic: 'س' * 201,
          homework: '',
        ),
        throwsArgumentError,
      );
      for (final bad in const [
        ClassChange(date: '2026-12-04', plan: ClassPlan.moved),
        ClassChange(
          date: '2026-12-04',
          plan: ClassPlan.moved,
          newTime: '18:00',
        ),
        ClassChange(
          date: '2026-12-04',
          plan: ClassPlan.cancelled,
          newTime: '18:00',
        ),
        ClassChange(date: '2026-12-04', plan: ClassPlan.extra),
        ClassChange(date: '2026-12-04', plan: ClassPlan.extra, newTime: '6:00'),
        ClassChange(
          date: '2026-12-04',
          plan: ClassPlan.extra,
          newTime: '18:00',
          durationMinutes: 5,
        ),
        ClassChange(
          date: '2028-01-01',
          plan: ClassPlan.extra,
          newTime: '18:00',
        ),
        ClassChange(date: '2026-12-04', plan: ClassPlan.unknown),
      ]) {
        await expectLater(repo.plan(_g1, bad), throwsArgumentError);
      }
      expect(await outbox.pending(), isEmpty);
    });

    test('the changes from a day on, moved onto it included', () async {
      await seed('class_days', serverDay('2026-11-20', {'plan': 'cancelled'}));
      await seed(
        'class_days',
        serverDay('2026-12-01', {
          'plan': 'moved',
          'newDate': '2026-12-05',
          'newTime': '18:00',
        }),
      );
      await seed('class_days', serverDay('2026-12-10', {'plan': 'cancelled'}));
      await seed('class_days', serverDay('2026-12-11', {'topic': 'س'}));
      expect(
        [
          for (final e in await repo.watchChanges('2026-12-04').first)
            e.row.date,
        ],
        ['2026-12-10', '2026-12-01'],
      );
    });

    test('the days with something written', () async {
      await seed('class_days', serverDay('2026-12-02', {'plan': 'cancelled'}));
      await seed('class_days', serverDay('2026-12-03', {'topic': 'س'}));
      await seed('class_days', serverDay('2026-12-04', {'homework': 'ص 1'}));
      await seed('class_days', serverDay('2026-12-05', {'homework': 'ص 2'}));
      expect(
        [
          for (final e
              in await repo.watchLogs('2026-12-02', '2026-12-04').first)
            e.row.date,
        ],
        ['2026-12-04', '2026-12-03'],
      );
    });

    test('a list being watched follows each write', () async {
      final seen = <int>[];
      final sub = repo.watchGroup(_g1).listen((l) => seen.add(l.length));
      await eventually(() => seen.isNotEmpty);
      await repo.log(
        groupId: _g1,
        date: '2026-12-04',
        topic: 'س',
        homework: '',
      );
      await eventually(() => seen.length > 1);
      await sub.cancel();
      expect(seen, [0, 1]);
    });
  });

  group('expenses', () {
    test('written, corrected and deleted', () async {
      await expenses.save(
        date: '2026-12-04',
        category: ExpenseCategory.rent,
        amount: Money.parse('1500'),
        note: ' القاعة ',
      );
      final sent = (await outbox.pending()).single;
      expect(sent.payloadMap, {
        'id': isA<String>(),
        'date': '2026-12-04',
        'category': 'rent',
        'amount': '1500.00',
        'note': 'القاعة',
      });
      final first = (await expenses.watchMonth('2026-12').first).single;
      expect(first.pending, isTrue);
      await expenses.save(
        id: first.row.id,
        date: '2026-12-03',
        category: ExpenseCategory.printing,
        amount: Money.parse('80.50'),
      );
      final e = (await expenses.watchMonth('2026-12').first).single;
      expect(e.row.category, ExpenseCategory.printing);
      expect(e.row.note, isNull);
      await expenses.delete(e.row.id);
      expect(await expenses.watchMonth('2026-12').first, isEmpty);
      expect((await outbox.pending()).last.type, 'expense.delete');
    });

    test('a correction of a confirmed one keeps who wrote it', () async {
      const id = '00000000-0000-4000-8000-0000000000e1';
      await seed('expenses', {
        'id': id,
        'date': '2026-12-01',
        'category': 'staff',
        'amount': '300.00',
        'note': 'س',
        'createdBy': 'u9',
      });
      await expenses.save(
        id: id,
        date: '2026-12-01',
        category: ExpenseCategory.staff,
        amount: Money.parse('350'),
        note: 'س',
      );
      final e = (await expenses.watchMonth('2026-12').first).single;
      expect(e.row.amount.toWire(), '350.00');
      expect(e.row.createdBy, 'u9');
      expect(e.pending, isFalse);
      expect(await expenses.watchMonth('2026-11').first, isEmpty);
    });

    test('nothing, and what is too far ahead, are refused', () async {
      for (final (date, amount) in [
        ('2026-12-04', '0'),
        ('2027-02-01', '10'),
        ('2026-13-01', '10'),
      ]) {
        await expectLater(
          expenses.save(
            date: date,
            category: ExpenseCategory.other,
            amount: Money.parse(amount),
          ),
          throwsArgumentError,
        );
      }
      expect(await outbox.pending(), isEmpty);
    });
  });
}
