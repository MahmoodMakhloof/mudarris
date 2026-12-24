import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/data/repos/follow_up_repository.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../support/eventually.dart';
import '../../support/fake_exams.dart';
import '../../support/fake_results.dart';
import '../../support/fake_students.dart';
import '../../support/ffi_db_opener.dart';

const _all = {Concern.absent, Concern.marks, Concern.homework, Concern.money};
const _today = '2026-12-24';

String _uuid(int n) =>
    '00000000-0000-4000-8000-${n.toString().padLeft(12, '0')}';

void main() {
  late Database db;
  late FollowUpRepository repo;
  late DateTime now;
  var rows = 0;

  Future<void> put(String table, Map<String, dynamic> data) async {
    final spec = feedTableFor(table)!;
    await db.insert(
      table,
      spec.toRow(data['id'] as String, data),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> student(String id, String name, {String status = 'active'}) =>
      put(
        'students',
        studentJson(id, name: name, groupId: fakeGroupId, status: status),
      );

  /// Marks of [table] on these days, oldest first.
  Future<void> marks(
    String table,
    String student,
    Map<String, String> days,
  ) async {
    for (final e in days.entries) {
      await put(table, {
        'id': _uuid(900000 + rows++),
        'studentId': student,
        'groupId': fakeGroupId,
        'date': e.key,
        'status': e.value,
        // Words that look like a status do not count as one.
        'notes': '"status":"absent" not_done',
        'markedBy': null,
      });
    }
  }

  Future<void> exam(
    int n,
    String date,
    Map<String, String> percents, {
    String status = 'finished',
    bool visible = true,
    String essays = 'none',
  }) async {
    await put('exams', {
      ...examJson(_uuid(n), status: status, title: 'امتحان $n'),
      'examDate': date,
    });
    for (final e in percents.entries) {
      await put('exam_results', {
        ...resultJson(e.key, essayState: essays, total: '20.00'),
        'id': examResultId(_uuid(n), e.key),
        'examId': _uuid(n),
        'percentage': e.value,
        'effectiveScore': (double.parse(e.value) / 5).toStringAsFixed(2),
        'familyVisible': visible,
      });
    }
  }

  setUp(() async {
    db = await FfiDbOpener().open('t1');
    now = DateTime.utc(2026, 12, 24, 10);
    repo = FollowUpRepository(db: db, now: () => now);
    await student(resStudent1, 'أحمد علي');
    await student(resStudent2, 'منى سعيد');
  });
  tearDown(() => db.close());

  Future<List<FollowUp>> needing({
    Set<Concern> concerns = _all,
    Map<String, ({int months, Money left})> owing = const {},
  }) => repo.needing(today: _today, concerns: concerns, owing: owing);

  test('two classes missed one after the other, up to the last one', () async {
    await marks('attendance', resStudent1, {
      '2026-12-12': 'present',
      '2026-12-15': 'absent',
      '2026-12-19': 'absent',
      '2026-12-22': 'absent',
    });
    // Came back since.
    await marks('attendance', resStudent2, {
      '2026-12-15': 'absent',
      '2026-12-19': 'absent',
      '2026-12-22': 'late',
    });
    final list = await needing();
    expect(list.single.student.id, resStudent1);
    expect(list.single.absentInRow, 3);
    expect(list.single.concerns, {Concern.absent});
    // Without the permission to see attendance it is not looked at.
    expect(await needing(concerns: {Concern.marks}), isEmpty);
  });

  test('one absence is not a pattern, and an old one is no news', () async {
    await marks('attendance', resStudent1, {'2026-12-22': 'absent'});
    await marks('attendance', resStudent2, {
      '2026-11-20': 'absent',
      '2026-11-24': 'absent',
    });
    expect(await needing(), isEmpty);
  });

  test('homework missed three times of the last four', () async {
    await marks('homework', resStudent1, {
      '2026-12-05': 'not_done',
      '2026-12-12': 'not_done',
      '2026-12-15': 'done',
      '2026-12-19': 'not_submitted',
      '2026-12-22': 'not_done',
    });
    await marks('homework', resStudent2, {
      '2026-12-15': 'not_done',
      '2026-12-19': 'late',
      '2026-12-22': 'not_done',
    });
    final f = (await needing()).single;
    expect(f.student.id, resStudent1);
    expect(f.homework, (missed: 3, of: 4));
  });

  test('marks that fell, and marks that stay under half', () async {
    await exam(1, '2026-10-10', {resStudent1: '90.00', resStudent2: '48.00'});
    await exam(2, '2026-11-01', {resStudent1: '86.00', resStudent2: '55.00'});
    await exam(3, '2026-11-20', {resStudent1: '70.00', resStudent2: '40.00'});
    await exam(4, '2026-12-15', {resStudent1: '60.00', resStudent2: '46.00'});
    final list = await needing();
    final fell = list.firstWhere((f) => f.student.id == resStudent1);
    expect(fell.marks!.before, 88);
    expect(fell.marks!.now, 65);
    final low = list.firstWhere((f) => f.student.id == resStudent2);
    expect(low.marks!.before, isNull);
    expect(low.marks!.now, 43);
  });

  test('an exam that is not marked yet says nothing', () async {
    await exam(1, '2026-12-01', {resStudent1: '30.00'});
    await exam(2, '2026-12-15', {resStudent1: '20.00'}, essays: 'pending');
    expect(await needing(), isEmpty);
  });

  test('two months past their day, for who may see money', () async {
    final owing = {
      resStudent1: (months: 2, left: Money.parse('500.00')),
      resStudent2: (months: 1, left: Money.parse('250.00')),
    };
    final f = (await needing(owing: owing)).single;
    expect(f.money, (months: 2, left: Money.parse('500.00')));
    expect(
      await needing(owing: owing, concerns: _all.difference({Concern.money})),
      isEmpty,
    );
  });

  test(
    'more reasons come first, and a student who left is not there',
    () async {
      await student(_uuid(7), 'ترك', status: 'inactive');
      for (final s in [resStudent1, resStudent2, _uuid(7)]) {
        await marks('attendance', s, {
          '2026-12-19': 'absent',
          '2026-12-22': 'absent',
        });
      }
      await marks('homework', resStudent2, {
        '2026-12-15': 'not_done',
        '2026-12-19': 'not_done',
        '2026-12-22': 'not_done',
      });
      expect(
        [for (final f in await needing()) f.student.id],
        [resStudent2, resStudent1],
      );
    },
  );

  test('who was dealt with stays out until something new happens', () async {
    await marks('attendance', resStudent1, {
      '2026-12-19': 'absent',
      '2026-12-22': 'absent',
    });
    var told = 0;
    final sub = repo.changes.listen((_) => told++);
    final f = (await needing()).single;
    await repo.dealtWith(f);
    expect(await needing(), isEmpty);
    await repo.bringBack(resStudent1);
    expect(await needing(), hasLength(1));
    await repo.dealtWith(f);
    // A third class missed is news.
    await marks('attendance', resStudent1, {'2026-12-24': 'absent'});
    expect((await needing()).single.absentInRow, 3);
    await repo.dealtWith((await needing()).single);
    expect(await needing(), isEmpty);
    // And after two weeks the same thing is asked about again.
    now = now.add(const Duration(days: 15));
    expect(await needing(), hasLength(1));
    await eventually(() => told >= 4);
    expect(told, 4);
    await sub.cancel();
  });

  test("a month: classes, homework and the exams the family may see", () async {
    await marks('attendance', resStudent1, {
      '2026-11-30': 'absent',
      '2026-12-01': 'present',
      '2026-12-05': 'late',
      '2026-12-08': 'absent',
      '2026-12-31': 'present',
    });
    await marks('homework', resStudent1, {
      '2026-12-01': 'done',
      '2026-12-05': 'late',
      '2026-12-08': 'not_submitted',
    });
    await exam(1, '2026-12-20', {resStudent1: '80.00'});
    await exam(2, '2026-12-10', {resStudent1: '95.00'});
    await exam(
      3,
      '2026-12-21',
      {resStudent1: '10.00'},
      status: 'ready',
      visible: false,
    );
    final month = await repo.month('2026-12');
    expect(month.keys, [resStudent1]);
    final r = month[resStudent1]!;
    expect((r.classes, r.absent, r.late), (4, 1, 1));
    expect((r.homework, r.homeworkMissed), (3, 1));
    expect(
      [for (final e in r.exams) (e.title, e.percent)],
      [('امتحان 2', 95.0), ('امتحان 1', 80.0)],
    );
    expect(r.exams.first.score.toWire(), '19.00');
  });

  test('a thousand students are counted by the database in a moment', () async {
    final batch = db.batch();
    final att = feedTableFor('attendance')!, st = feedTableFor('students')!;
    for (var i = 0; i < 1000; i++) {
      final id = _uuid(10000 + i);
      batch.insert('students', st.toRow(id, studentJson(id, name: 'طالب $i')));
      for (var d = 0; d < 16; d++) {
        final data = {
          'id': _uuid(2000000 + i * 20 + d),
          'studentId': id,
          'groupId': fakeGroupId,
          'date': '2026-12-${(d + 5).toString().padLeft(2, '0')}',
          'status': i % 10 == 0 && d > 13 ? 'absent' : 'present',
          'notes': null,
          'markedBy': null,
        };
        batch.insert('attendance', att.toRow(data['id'] as String, data));
      }
    }
    await batch.commit(noResult: true);
    final watch = Stopwatch()..start();
    expect(await needing(), hasLength(100));
    // About 100 ms here; the limit only catches a query that stopped using the database.
    expect(watch.elapsedMilliseconds, lessThan(1500));
  });
}
