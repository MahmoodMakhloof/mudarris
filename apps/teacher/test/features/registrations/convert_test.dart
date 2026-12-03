import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/data/repos/registrations_repository.dart';
import 'package:mudarris_teacher/data/repos/students_repository.dart';
import 'package:mudarris_teacher/data/sync/command_specs.dart';
import 'package:mudarris_teacher/data/sync/feed_applier.dart';
import 'package:mudarris_teacher/data/sync/outbox.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../data/sync/harness.dart';
import '../../support/ffi_db_opener.dart';

const _r1 = '00000000-0000-4000-8000-0000000000c1';
const _r2 = '00000000-0000-4000-8000-0000000000c2';
const _g1 = '00000000-0000-4000-8000-000000000001';

Map<String, dynamic> regJson(
  String id, {
  String name = 'منى سعيد',
  String? phone = '01012345678',
  String parentPhone = '01112345678',
  String? exemptionReason,
  String submittedAt = '2026-12-01T10:00:00.000Z',
}) => {
  'id': id,
  'name': name,
  'gradeYear': '2nd_secondary',
  'phone': phone,
  'parentPhone': parentPhone,
  'areaName': 'مدينة نصر',
  'exemptionReason': exemptionReason,
  'submittedAt': submittedAt,
};

void main() {
  late Database db;
  late Outbox outbox;
  late RegistrationsRepository repo;

  setUp(() async {
    db = await FfiDbOpener().open('t1');
    outbox = Outbox(db);
    repo = RegistrationsRepository(db: db, outbox: outbox);
  });
  tearDown(() => db.close());

  Future<void> seedReg(Map<String, dynamic> j) async {
    final spec = feedTableFor('pending_registrations')!;
    await db.insert(
      spec.table,
      spec.toRow(j['id'] as String, j),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<Map<String, Object?>>> students() => db.query('students');
  Future<List<Map<String, Object?>>> regs() =>
      db.query('pending_registrations');
  Future<Map<String, dynamic>> lastPayload() async =>
      (await outbox.pending()).last.payloadMap;

  Future<void> expectNothingEnqueued(Future<void> Function() call) async {
    final before = await outbox.count();
    await expectLater(call(), throwsA(anything));
    expect(await outbox.count(), before);
  }

  test('both commands are registered with a label and edit_students', () {
    for (final t in [
      'pending_registration.convert',
      'pending_registration.dismiss',
    ]) {
      expect(kCommandSpecs[t]!.permission, 'edit_students');
      expect(commandLabelAr(t), isNot(startsWith('إجراء')));
    }
  });

  group('convert', () {
    test(
      'enqueues the strict payload: the registration id and a student with its own id',
      () async {
        await seedReg(regJson(_r1));
        final sid = await repo.convert(
          _r1,
          const StudentDraft(
            name: ' منى سعيد ',
            phone: '٠١٠١٢٣٤٥٦٧٨',
            parentPhone: '01112345678',
            groupId: _g1,
            exemptionReason: 'orphan',
          ),
        );
        final e = (await outbox.pending()).single;
        expect(e.type, 'pending_registration.convert');
        final p = e.payloadMap;
        expect(p.keys.toSet(), {'id', 'student'});
        expect(p['id'], _r1);
        final s = (p['student'] as Map).cast<String, dynamic>();
        // The server uses the id the client sends, so the phone shows the same row.
        expect(s['id'], sid);
        expect(s['id'], matches(RegExp(r'^[0-9a-f-]{36}$')));
        expect(s['cardCode'], matches(RegExp(r'^[0-9A-HJKMNP-TV-Z]{8}$')));
        expect(s['name'], 'منى سعيد');
        expect(s['phone'], '01012345678');
        expect(s['parentPhone'], '01112345678');
        expect(s['groupId'], _g1);
        expect(s['exemptionReason'], 'orphan');
      },
    );

    test(
      'refuses what the strict schema refuses; nothing is enqueued',
      () async {
        await seedReg(regJson(_r1));
        await expectNothingEnqueued(
          () => repo.convert(_r1, const StudentDraft(name: '  ')),
        );
        await expectNothingEnqueued(
          () => repo.convert(_r1, const StudentDraft(name: 'س', phone: '123')),
        );
        await expectNothingEnqueued(
          () => repo.convert(_r1, const StudentDraft(name: 'س', groupId: 'x')),
        );
        await expectNothingEnqueued(
          () => repo.convert('not-a-uuid', const StudentDraft(name: 'س')),
        );
        // free without a reason breaks the merged-state rule
        await expectNothingEnqueued(
          () => repo.convert(
            _r1,
            const StudentDraft(name: 'س', discountType: 'free'),
          ),
        );
      },
    );

    test('a registration the phone does not have is refused', () async {
      await expectLater(
        repo.convert(_r1, const StudentDraft(name: 'س')),
        throwsA(isA<RegistrationGone>()),
      );
      expect(await outbox.count(), 0);
    });

    test(
      'projection: the registration leaves the list and a pending student appears',
      () async {
        await seedReg(regJson(_r1));
        await seedReg(regJson(_r2, name: 'علي'));
        final sid = await repo.convert(_r1, const StudentDraft(name: 'منى'));
        expect((await repo.watch().first).map((r) => r.id), [_r2]);
        final rows = await students();
        expect(rows.single['id'], sid);
        expect(rows.single[kPendingColumn], 1);
        expect(
          rows.single[kPendingCommandColumn],
          (await outbox.pending()).single.commandId,
        );
        final listed = await StudentsRepository(
          db: db,
          outbox: outbox,
        ).watch().first;
        expect(listed.single.pending, isTrue);
        expect(listed.single.student.name, 'منى');
      },
    );

    test(
      're-projection is idempotent and rewrites pending_command_id',
      () async {
        await seedReg(regJson(_r1));
        final sid = await repo.convert(_r1, const StudentDraft(name: 'منى'));
        final e = (await outbox.pending()).single;
        final spec = kCommandSpecs[e.type]!;
        await db.transaction(
          (tx) => spec.applyLocal(tx, e.payloadMap, 'cmd-2'),
        );
        await db.transaction(
          (tx) => spec.applyLocal(tx, e.payloadMap, 'cmd-2'),
        );
        final rows = await students();
        expect(rows, hasLength(1));
        expect(rows.single['id'], sid);
        expect(rows.single[kPendingCommandColumn], 'cmd-2');
        expect(await regs(), isEmpty);
      },
    );

    test(
      'never touches an authoritative student with the same id (natural key)',
      () async {
        await seedReg(regJson(_r1));
        final sid = await repo.convert(_r1, const StudentDraft(name: 'منى'));
        final spec = feedTableFor('students')!;
        final server = {
          ...studentDataFrom(sid),
          'name': 'اسم السيرفر',
          'cardCode': 'ZZZZ2222',
        };
        await db.insert(
          spec.table,
          spec.toRow(sid, server),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        final e = (await outbox.pending()).single;
        await db.transaction(
          (tx) =>
              kCommandSpecs[e.type]!.applyLocal(tx, e.payloadMap, e.commandId),
        );
        final rows = await students();
        expect(rows, hasLength(1));
        expect(rows.single[kPendingColumn], 0);
        expect(spec.decodeData(rows.single)['name'], 'اسم السيرفر');
      },
    );
  });

  group('dismiss', () {
    test('payload is {id}; the registration disappears; idempotent', () async {
      await seedReg(regJson(_r1));
      await seedReg(regJson(_r2));
      await repo.dismiss(_r1);
      expect(await lastPayload(), {'id': _r1});
      expect((await repo.watch().first).map((r) => r.id), [_r2]);
      final e = (await outbox.pending()).single;
      await db.transaction(
        (tx) =>
            kCommandSpecs[e.type]!.applyLocal(tx, e.payloadMap, e.commandId),
      );
      expect((await repo.watch().first).map((r) => r.id), [_r2]);
    });

    test('bad id and unknown registration are refused', () async {
      await expectNothingEnqueued(() => repo.dismiss('nope'));
      await expectLater(repo.dismiss(_r1), throwsA(isA<RegistrationGone>()));
      expect(await outbox.count(), 0);
    });
  });

  group('watch', () {
    test('newest first', () async {
      await seedReg(regJson(_r1, submittedAt: '2026-12-01T10:00:00.000Z'));
      await seedReg(regJson(_r2, submittedAt: '2026-12-02T10:00:00.000Z'));
      expect((await repo.watch().first).map((r) => r.id), [_r2, _r1]);
    });
  });

  group('through the fake server', () {
    test(
      'a rejected convert: resetAndPull wipes the phantom student and brings the registration back',
      () async {
        final h = await Harness.create(specs: kCommandSpecs);
        addTearDown(() => h.db.close());
        final applier = FeedApplier(db: h.db, api: h.api, outbox: h.outbox);
        final r = RegistrationsRepository(db: h.db, outbox: h.outbox);
        h.fake.seedEntity('pending_registrations', regJson(_r1));
        await applier.pullAll();
        expect((await r.watch().first).map((x) => x.id), [_r1]);

        // A group the server does not have: not_found.
        await r.convert(
          _r1,
          const StudentDraft(
            name: 'منى',
            groupId: '00000000-0000-4000-8000-0000000000ff',
          ),
        );
        expect(await r.watch().first, isEmpty);
        expect(await h.db.query('students'), hasLength(1));

        final report = await h.engine.flush();
        expect(report.rejected, 1);
        await applier.resetAndPull();
        expect(await h.db.query('students'), isEmpty);
        expect((await r.watch().first).map((x) => x.id), [_r1]);
      },
    );

    test(
      'an accepted convert: the student is the server row with the same id',
      () async {
        final h = await Harness.create(specs: kCommandSpecs);
        addTearDown(() => h.db.close());
        final applier = FeedApplier(db: h.db, api: h.api, outbox: h.outbox);
        final r = RegistrationsRepository(db: h.db, outbox: h.outbox);
        h.fake.seedEntity('pending_registrations', regJson(_r1));
        await applier.pullAll();
        final sid = await r.convert(_r1, const StudentDraft(name: 'منى'));
        final report = await h.engine.flush();
        expect(report.applied, 1);
        await applier.pullAll();
        final rows = await h.db.query('students');
        expect(rows.single['id'], sid);
        expect(rows.single[kPendingColumn], 0);
        expect(await h.db.query('pending_registrations'), isEmpty);
      },
    );
  });
}

Map<String, dynamic> studentDataFrom(String id) => {
  'id': id,
  'name': 'x',
  'cardCode': 'ABCD2345',
  'phone': null,
  'parentName': null,
  'parentPhone': null,
  'groupId': null,
  'discountType': 'none',
  'discountValue': '0.00',
  'discountIsPercent': true,
  'exemptionReason': null,
  'familyId': null,
  'isPrivate': false,
  'customMonthlyFee': null,
  'privateSchedule': null,
  'status': 'active',
  'notes': null,
  'joinDate': '2026-12-01',
  'deletedAt': null,
  'updatedAt': '2026-12-01T00:00:00.000Z',
};
