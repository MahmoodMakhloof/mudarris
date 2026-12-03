import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/core/tenant_clock.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/data/repos/homework_repository.dart';
import 'package:mudarris_teacher/data/sync/command_specs.dart';
import 'package:mudarris_teacher/data/sync/outbox.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../support/fake_profile.dart';
import '../../support/ffi_db_opener.dart';

const _s1 = '00000000-0000-4000-8000-0000000000a1';
const _s2 = '00000000-0000-4000-8000-0000000000a2';
const _g1 = '00000000-0000-4000-8000-000000000001';
const _g2 = '00000000-0000-4000-8000-000000000002';

/// 23:30 UTC on 3 Dec = 01:30 on 4 Dec in Cairo (UTC+2 in winter).
final _now = DateTime.utc(2026, 12, 3, 23, 30);

void main() {
  late Database db;
  late Outbox outbox;
  late HomeworkRepository repo;

  HomeworkRepository build({Map<String, dynamic>? profile}) =>
      HomeworkRepository(
        db: db,
        outbox: outbox,
        profile: FakeProfileAccess(profile ?? profileJson()),
        now: () => _now,
      );

  setUp(() async {
    db = await FfiDbOpener().open('t1');
    outbox = Outbox(db);
    repo = build();
  });
  tearDown(() => db.close());

  Future<void> seedServerRow(
    String status, {
    String date = '2026-12-04',
  }) async {
    final spec = feedTableFor('homework')!;
    final id = sessionRowId(SessionKind.homework, _s1, _g1, date);
    await db.insert(
      spec.table,
      spec.toRow(id, {
        'id': id,
        'studentId': _s1,
        'groupId': _g1,
        'date': date,
        'status': status,
        'notes': null,
        'markedBy': 'u9',
      }),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<Map<String, Object?>>> rows() => db.query('homework');

  test('commands are registered with Arabic labels and mark_homework', () {
    for (final t in ['homework.mark', 'homework.clear']) {
      expect(kCommandSpecs[t]!.labelAr, isNotEmpty);
      expect(kCommandSpecs[t]!.permission, 'mark_homework');
    }
  });

  test('tenantToday follows the profile timezone, DST included', () {
    expect(tenantToday('Africa/Cairo', now: _now), '2026-12-04');
    expect(_now.toIso8601String().substring(0, 10), '2026-12-03');
    // Summer: Cairo is UTC+3, so 22:30 UTC is already the next day.
    expect(
      tenantToday('Africa/Cairo', now: DateTime.utc(2026, 7, 1, 21, 30)),
      '2026-07-02',
    );
    expect(
      tenantToday('Africa/Cairo', now: DateTime.utc(2026, 7, 1, 20, 30)),
      '2026-07-01',
    );
    // An unknown zone falls back to the Egyptian default, never to the device.
    expect(tenantToday('Mars/Base', now: _now), '2026-12-04');
  });

  test(
    'marking twice offline: one local row, two outbox entries in order',
    () async {
      await repo.mark(
        studentId: _s1,
        groupId: _g1,
        date: '2026-12-04',
        status: HomeworkStatus.notDone,
      );
      await repo.mark(
        studentId: _s1,
        groupId: _g1,
        date: '2026-12-04',
        status: HomeworkStatus.done,
        notes: ' جاء متأخرًا ',
      );
      final r = await rows();
      expect(r, hasLength(1));
      expect(
        r.single['id'],
        sessionRowId(SessionKind.homework, _s1, _g1, '2026-12-04'),
      );
      final pend = await outbox.pending();
      expect(pend.map((e) => e.type), ['homework.mark', 'homework.mark']);
      expect(pend[0].payloadMap, {
        'studentId': _s1,
        'groupId': _g1,
        'date': '2026-12-04',
        'status': 'not_done',
      });
      expect(pend[1].payloadMap['status'], 'done');
      expect(pend[1].payloadMap['notes'], 'جاء متأخرًا');
      expect(pend[0].seq, lessThan(pend[1].seq));
      // The row follows the latest command.
      expect(r.single[kPendingColumn], 1);
      expect(r.single[kPendingCommandColumn], pend[1].commandId);
      final shown = await repo.forSession(_g1, '2026-12-04');
      expect(shown.single.row.status, HomeworkStatus.done);
      expect(shown.single.pending, isTrue);
    },
  );

  test(
    'a mark over a server row updates it in place and keeps it authoritative',
    () async {
      await seedServerRow('not_done');
      await repo.mark(
        studentId: _s1,
        groupId: _g1,
        date: '2026-12-04',
        status: HomeworkStatus.late,
      );
      final r = await rows();
      expect(r, hasLength(1));
      expect(r.single[kPendingColumn], 0);
      expect(r.single[kPendingCommandColumn], isNull);
      expect(
        (await repo.forSession(_g1, '2026-12-04')).single.row.status,
        HomeworkStatus.late,
      );
    },
  );

  test(
    're-projection is idempotent and never duplicates the natural key',
    () async {
      await repo.mark(
        studentId: _s1,
        groupId: _g1,
        date: '2026-12-04',
        status: HomeworkStatus.done,
      );
      final e = (await outbox.pending()).single;
      final spec = kCommandSpecs['homework.mark']!;
      for (var i = 0; i < 3; i++) {
        await db.transaction(
          (tx) => spec.applyLocal(tx, e.payloadMap, e.commandId),
        );
      }
      expect(await rows(), hasLength(1));
      // A feed row under the natural key replaces the pending one (same id).
      await seedServerRow('not_done');
      await db.transaction(
        (tx) => spec.applyLocal(tx, e.payloadMap, e.commandId),
      );
      expect(await rows(), hasLength(1));
    },
  );

  test(
    'a row stored under another id for the same key is reused, not doubled',
    () async {
      final spec = feedTableFor('homework')!;
      await db.insert(
        spec.table,
        spec.toRow('legacy-id', {
          'id': 'legacy-id',
          'studentId': _s1,
          'groupId': _g1,
          'date': '2026-12-04',
          'status': 'not_done',
          'notes': null,
          'markedBy': null,
        }),
      );
      await repo.mark(
        studentId: _s1,
        groupId: _g1,
        date: '2026-12-04',
        status: HomeworkStatus.done,
      );
      expect(await rows(), hasLength(1));
    },
  );

  test(
    'clear removes the local row, enqueues homework.clear, is idempotent',
    () async {
      await repo.mark(
        studentId: _s1,
        groupId: _g1,
        date: '2026-12-04',
        status: HomeworkStatus.done,
      );
      await repo.clear(studentId: _s1, groupId: _g1, date: '2026-12-04');
      expect(await rows(), isEmpty);
      final pend = await outbox.pending();
      expect(pend.map((e) => e.type), ['homework.mark', 'homework.clear']);
      expect(pend.last.payloadMap, {
        'studentId': _s1,
        'groupId': _g1,
        'date': '2026-12-04',
      });
      final spec = kCommandSpecs['homework.clear']!;
      await db.transaction(
        (tx) => spec.applyLocal(tx, pend.last.payloadMap, pend.last.commandId),
      );
      expect(await rows(), isEmpty);
      // Clearing a server row removes it locally too.
      await seedServerRow('done', date: '2026-12-02');
      await repo.clear(studentId: _s1, groupId: _g1, date: '2026-12-02');
      expect(await rows(), isEmpty);
    },
  );

  test('the date may be at most tomorrow in the tenant timezone', () async {
    // Cairo today is 2026-12-04 (the UTC date is the 3rd).
    for (final ok in ['2026-12-04', '2026-12-05', '2026-11-01']) {
      await repo.mark(
        studentId: _s1,
        groupId: _g1,
        date: ok,
        status: HomeworkStatus.done,
      );
    }
    expect(await outbox.pending(), hasLength(3));
    await expectLater(
      repo.mark(
        studentId: _s1,
        groupId: _g1,
        date: '2026-12-06',
        status: HomeworkStatus.done,
      ),
      throwsA(
        isA<HomeworkDateTooFar>().having(
          (e) => e.message,
          'message',
          'لا يمكن التسجيل لتاريخ بعد الغد',
        ),
      ),
    );
    await expectLater(
      repo.clear(studentId: _s1, groupId: _g1, date: '2026-12-06'),
      throwsA(isA<HomeworkDateTooFar>()),
    );
    expect(await outbox.pending(), hasLength(3));
    // A tenant far east is a day further on.
    final east = build(
      profile: {...profileJson(), 'timezone': 'Pacific/Kiritimati'},
    );
    expect(await east.today(), '2026-12-04');
    final west = build(
      profile: {...profileJson(), 'timezone': 'Pacific/Pago_Pago'},
    );
    expect(await west.today(), '2026-12-03');
    await expectLater(
      west.mark(
        studentId: _s1,
        groupId: _g1,
        date: '2026-12-05',
        status: HomeworkStatus.done,
      ),
      throwsA(isA<HomeworkDateTooFar>()),
    );
  });

  test('refuses what the strict schema refuses, before enqueueing', () async {
    Future<void> m({
      String s = _s1,
      String g = _g1,
      String d = '2026-12-04',
      HomeworkStatus st = HomeworkStatus.done,
      String? notes,
    }) =>
        repo.mark(studentId: s, groupId: g, date: d, status: st, notes: notes);
    await expectLater(m(s: 'nope'), throwsArgumentError);
    await expectLater(m(g: 'nope'), throwsArgumentError);
    await expectLater(m(d: '2026-02-30'), throwsArgumentError);
    await expectLater(m(d: '4/12/2026'), throwsArgumentError);
    await expectLater(m(st: HomeworkStatus.unknown), throwsArgumentError);
    await expectLater(m(notes: 'n' * 1001), throwsArgumentError);
    await expectLater(
      repo.clear(studentId: _s1, groupId: 'x', date: '2026-12-04'),
      throwsArgumentError,
    );
    expect(await outbox.pending(), isEmpty);
    // Upper-case ids are lowercased like the server's zUuid.
    await repo.mark(
      studentId: _s1.toUpperCase(),
      groupId: _g1,
      date: '2026-12-04',
      status: HomeworkStatus.done,
      notes: '   ',
    );
    final p = (await outbox.pending()).single.payloadMap;
    expect(p['studentId'], _s1);
    expect(p.containsKey('notes'), isFalse);
  });

  test(
    'forSession lists one group and day; watchStudent one student',
    () async {
      await repo.mark(
        studentId: _s1,
        groupId: _g1,
        date: '2026-12-04',
        status: HomeworkStatus.done,
      );
      await repo.mark(
        studentId: _s2,
        groupId: _g1,
        date: '2026-12-04',
        status: HomeworkStatus.notDone,
      );
      await repo.mark(
        studentId: _s1,
        groupId: _g2,
        date: '2026-12-04',
        status: HomeworkStatus.late,
      );
      await repo.mark(
        studentId: _s1,
        groupId: _g1,
        date: '2026-12-03',
        status: HomeworkStatus.notDone,
      );
      expect(await repo.forSession(_g1, '2026-12-04'), hasLength(2));
      expect(await repo.forSession(_g2, '2026-12-04'), hasLength(1));
      final mine = await repo.watchStudent(_s1).first;
      expect(mine.map((e) => e.row.date), [
        '2026-12-04',
        '2026-12-04',
        '2026-12-03',
      ]);
    },
  );

  test('the homework id differs from the attendance id for the same key', () {
    final a = sessionRowId(SessionKind.attendance, _s1, _g1, '2026-12-04');
    final h = sessionRowId(SessionKind.homework, _s1, _g1, '2026-12-04');
    expect(h, isNot(a));
  });

  test('marking late enqueues homework.mark with status late', () async {
    await repo.mark(
      studentId: _s1,
      groupId: _g1,
      date: '2026-12-04',
      status: HomeworkStatus.late,
    );
    final e = (await outbox.pending()).single;
    expect(e.type, 'homework.mark');
    expect(e.payloadMap['status'], 'late');
    expect(
      (await rows()).single['id'],
      sessionRowId(SessionKind.homework, _s1, _g1, '2026-12-04'),
    );
  });

  test('all four statuses are accepted, with their wire values', () async {
    final wires = <String>[];
    for (final st in [
      HomeworkStatus.notSubmitted,
      HomeworkStatus.done,
      HomeworkStatus.notDone,
      HomeworkStatus.late,
    ]) {
      await repo.mark(
        studentId: _s1,
        groupId: _g1,
        date: '2026-12-04',
        status: st,
      );
      wires.add((await outbox.pending()).last.payloadMap['status'] as String);
    }
    expect(wires, ['not_submitted', 'done', 'not_done', 'late']);
  });

  test('homework and attendance rows of one key never collide', () async {
    final spec = feedTableFor('attendance')!;
    final id = sessionRowId(SessionKind.attendance, _s1, _g1, '2026-12-04');
    await db.insert(
      spec.table,
      spec.toRow(id, {
        'id': id,
        'studentId': _s1,
        'groupId': _g1,
        'date': '2026-12-04',
        'status': 'present',
        'notes': null,
        'markedBy': null,
      }),
    );
    await repo.mark(
      studentId: _s1,
      groupId: _g1,
      date: '2026-12-04',
      status: HomeworkStatus.done,
    );
    expect(await db.query('attendance'), hasLength(1));
    expect(await rows(), hasLength(1));
  });
}
