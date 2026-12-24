import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/core/tenant_clock.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/data/repos/attendance_repository.dart';
import 'package:mudarris_teacher/data/repos/students_repository.dart';
import 'package:mudarris_teacher/data/sync/command_specs.dart';
import 'package:mudarris_teacher/data/sync/outbox.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../support/fake_profile.dart';
import '../../support/ffi_db_opener.dart';
import 'students_repository_test.dart' show feedStudent;

const _s1 = '00000000-0000-4000-8000-0000000000a1';
const _s2 = '00000000-0000-4000-8000-0000000000a2';
const _g1 = '00000000-0000-4000-8000-000000000001';
const _g2 = '00000000-0000-4000-8000-000000000002';

/// 23:30 UTC on 3 Dec = 01:30 on 4 Dec in Cairo (UTC+2 in winter).
final _now = DateTime.utc(2026, 12, 3, 23, 30);

void main() {
  late Database db;
  late Outbox outbox;
  late AttendanceRepository repo;

  AttendanceRepository build({Map<String, dynamic>? profile}) =>
      AttendanceRepository(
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
    final spec = feedTableFor('attendance')!;
    final id = sessionRowId(SessionKind.attendance, _s1, _g1, date);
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

  Future<List<Map<String, Object?>>> rows() => db.query('attendance');

  group('a class made up with another group', () {
    Future<void> put(String table, Map<String, dynamic> json) async {
      final spec = feedTableFor(table)!;
      await db.insert(spec.table, spec.toRow(json['id'] as String, json));
    }

    Future<void> came(String group, String date, [String status = 'present']) =>
        put('attendance', {
          'id': sessionRowId(SessionKind.attendance, _s1, group, date),
          'studentId': _s1,
          'groupId': group,
          'date': date,
          'status': status,
          'notes': null,
          'markedBy': 'u9',
        });

    /// Friday 4 December is the class of the page.
    Future<String?> madeUp() async =>
        (await repo.watchMadeUp(_g1, '2026-12-04').first)[_s1]?.date;

    setUp(() => put('students', feedStudent(_s1, groupId: _g1)));

    test('he came to his last one, then to another: this one', () async {
      await came(_g1, '2026-12-01');
      await came(_g2, '2026-12-03', 'late');
      expect(await madeUp(), '2026-12-03');
    });

    test(
      'he missed his last one: that one, and he is waited for here',
      () async {
        await came(_g1, '2026-12-01', 'absent');
        await came(_g2, '2026-12-03');
        expect(await madeUp(), isNull);
      },
    );

    test(
      'nothing of the week before, of a class missed too, or before his own last one',
      () async {
        await came(_g1, '2026-11-24');
        await came(_g2, '2026-11-27');
        expect(await madeUp(), isNull);
        await came(_g2, '2026-12-03', 'absent');
        expect(await madeUp(), isNull);
        await came(_g2, '2026-11-29');
        await came(_g1, '2026-12-01');
        expect(await madeUp(), isNull);
      },
    );

    test('a student who moved here has made up nothing', () async {
      await came(_g2, '2026-12-01');
      expect(await madeUp(), isNull);
    });

    test('a mark of this phone counts before it is sent', () async {
      await came(_g1, '2026-12-01');
      await repo.mark(
        studentId: _s1,
        groupId: _g2,
        date: '2026-12-03',
        status: AttendanceStatus.present,
      );
      expect(await madeUp(), '2026-12-03');
    });
  });

  test('commands are registered with Arabic labels and mark_attendance', () {
    for (final t in ['attendance.mark', 'attendance.clear']) {
      expect(kCommandSpecs[t]!.labelAr, isNotEmpty);
      expect(kCommandSpecs[t]!.permission, 'mark_attendance');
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
        status: AttendanceStatus.absent,
      );
      await repo.mark(
        studentId: _s1,
        groupId: _g1,
        date: '2026-12-04',
        status: AttendanceStatus.present,
        notes: ' جاء متأخرًا ',
      );
      final r = await rows();
      expect(r, hasLength(1));
      expect(
        r.single['id'],
        sessionRowId(SessionKind.attendance, _s1, _g1, '2026-12-04'),
      );
      final pend = await outbox.pending();
      expect(pend.map((e) => e.type), ['attendance.mark', 'attendance.mark']);
      expect(pend[0].payloadMap, {
        'studentId': _s1,
        'groupId': _g1,
        'date': '2026-12-04',
        'status': 'absent',
      });
      expect(pend[1].payloadMap['status'], 'present');
      expect(pend[1].payloadMap['notes'], 'جاء متأخرًا');
      expect(pend[0].seq, lessThan(pend[1].seq));
      // The row follows the latest command.
      expect(r.single[kPendingColumn], 1);
      expect(r.single[kPendingCommandColumn], pend[1].commandId);
      final shown = await repo.forSession(_g1, '2026-12-04');
      expect(shown.single.row.status, AttendanceStatus.present);
      expect(shown.single.pending, isTrue);
    },
  );

  test(
    'a mark over a server row updates it in place and keeps it authoritative',
    () async {
      await seedServerRow('absent');
      await repo.mark(
        studentId: _s1,
        groupId: _g1,
        date: '2026-12-04',
        status: AttendanceStatus.late,
      );
      final r = await rows();
      expect(r, hasLength(1));
      expect(r.single[kPendingColumn], 0);
      expect(r.single[kPendingCommandColumn], isNull);
      expect(
        (await repo.forSession(_g1, '2026-12-04')).single.row.status,
        AttendanceStatus.late,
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
        status: AttendanceStatus.present,
      );
      final e = (await outbox.pending()).single;
      final spec = kCommandSpecs['attendance.mark']!;
      for (var i = 0; i < 3; i++) {
        await db.transaction(
          (tx) => spec.applyLocal(tx, e.payloadMap, e.commandId),
        );
      }
      expect(await rows(), hasLength(1));
      // A feed row under the natural key replaces the pending one (same id).
      await seedServerRow('absent');
      await db.transaction(
        (tx) => spec.applyLocal(tx, e.payloadMap, e.commandId),
      );
      expect(await rows(), hasLength(1));
    },
  );

  test(
    'a row stored under another id for the same key is reused, not doubled',
    () async {
      final spec = feedTableFor('attendance')!;
      await db.insert(
        spec.table,
        spec.toRow('legacy-id', {
          'id': 'legacy-id',
          'studentId': _s1,
          'groupId': _g1,
          'date': '2026-12-04',
          'status': 'absent',
          'notes': null,
          'markedBy': null,
        }),
      );
      await repo.mark(
        studentId: _s1,
        groupId: _g1,
        date: '2026-12-04',
        status: AttendanceStatus.present,
      );
      expect(await rows(), hasLength(1));
    },
  );

  test(
    'clear removes the local row, enqueues attendance.clear, is idempotent',
    () async {
      await repo.mark(
        studentId: _s1,
        groupId: _g1,
        date: '2026-12-04',
        status: AttendanceStatus.present,
      );
      await repo.clear(studentId: _s1, groupId: _g1, date: '2026-12-04');
      expect(await rows(), isEmpty);
      final pend = await outbox.pending();
      expect(pend.map((e) => e.type), ['attendance.mark', 'attendance.clear']);
      expect(pend.last.payloadMap, {
        'studentId': _s1,
        'groupId': _g1,
        'date': '2026-12-04',
      });
      final spec = kCommandSpecs['attendance.clear']!;
      await db.transaction(
        (tx) => spec.applyLocal(tx, pend.last.payloadMap, pend.last.commandId),
      );
      expect(await rows(), isEmpty);
      // Clearing a server row removes it locally too.
      await seedServerRow('present', date: '2026-12-02');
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
        status: AttendanceStatus.present,
      );
    }
    expect(await outbox.pending(), hasLength(3));
    await expectLater(
      repo.mark(
        studentId: _s1,
        groupId: _g1,
        date: '2026-12-06',
        status: AttendanceStatus.present,
      ),
      throwsA(
        isA<AttendanceDateTooFar>().having(
          (e) => e.message,
          'message',
          'ماينفعش تسجّل ليوم بعد بكرة',
        ),
      ),
    );
    await expectLater(
      repo.clear(studentId: _s1, groupId: _g1, date: '2026-12-06'),
      throwsA(isA<AttendanceDateTooFar>()),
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
        status: AttendanceStatus.present,
      ),
      throwsA(isA<AttendanceDateTooFar>()),
    );
  });

  test('refuses what the strict schema refuses, before enqueueing', () async {
    Future<void> m({
      String s = _s1,
      String g = _g1,
      String d = '2026-12-04',
      AttendanceStatus st = AttendanceStatus.present,
      String? notes,
    }) =>
        repo.mark(studentId: s, groupId: g, date: d, status: st, notes: notes);
    await expectLater(m(s: 'nope'), throwsArgumentError);
    await expectLater(m(g: 'nope'), throwsArgumentError);
    await expectLater(m(d: '2026-02-30'), throwsArgumentError);
    await expectLater(m(d: '4/12/2026'), throwsArgumentError);
    await expectLater(m(st: AttendanceStatus.unknown), throwsArgumentError);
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
      status: AttendanceStatus.present,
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
        status: AttendanceStatus.present,
      );
      await repo.mark(
        studentId: _s2,
        groupId: _g1,
        date: '2026-12-04',
        status: AttendanceStatus.absent,
      );
      await repo.mark(
        studentId: _s1,
        groupId: _g2,
        date: '2026-12-04',
        status: AttendanceStatus.late,
      );
      await repo.mark(
        studentId: _s1,
        groupId: _g1,
        date: '2026-12-03',
        status: AttendanceStatus.absent,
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

  group('ScanResolver', () {
    late StudentsRepository students;
    late ScanResolver resolver;

    setUp(() async {
      students = StudentsRepository(db: db, outbox: outbox);
      resolver = ScanResolver(students);
      final spec = feedTableFor('students')!;
      for (final d in [
        feedStudent(_s1, name: 'أحمد', cardCode: 'ABCD2345', groupId: _g1),
        feedStudent(
          _s2,
          name: 'منى',
          cardCode: 'ZZZZ9999',
          deletedAt: '2026-12-01T00:00:00.000Z',
        ),
      ]) {
        await db.insert(spec.table, spec.toRow(d['id'] as String, d));
      }
    });

    test('a card code finds its student, case-insensitively', () async {
      expect((await resolver.resolve('ABCD2345'))!.id, _s1);
      expect((await resolver.resolve(' abcd2345 '))!.id, _s1);
    });

    test('an unknown or deleted card is null', () async {
      expect(await resolver.resolve('QQQQ2345'), isNull);
      expect(await resolver.resolve('ZZZZ9999'), isNull);
    });

    test(
      'an access-code URL or anything else is rejected with the message',
      () async {
        for (final bad in [
          'https://mudarris.online/p#ABCD-EFGH-JKMN',
          'ABCD-EFGH-JKMN',
          'ABCD234',
          'ABCD23456',
          'ABCD234I',
          '',
          'hello',
        ]) {
          await expectLater(
            resolver.resolve(bad),
            throwsA(
              isA<ScanRejected>().having(
                (e) => e.message,
                'message',
                'ده مش كارت طالب',
              ),
            ),
            reason: bad,
          );
        }
      },
    );
  });
}
