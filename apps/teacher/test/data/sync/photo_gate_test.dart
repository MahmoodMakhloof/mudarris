import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/data/sync/outbox.dart';

import 'harness.dart';

/// Task 13 parked minor (a): the `photo_gate:<commandId>` counter must not outlive its
/// command.
void main() {
  late Harness h;
  setUp(() async => h = await Harness.create());
  tearDown(() => h.db.close());

  Future<void> gate(String id, [int n = 3]) => h.db.insert(
    LocalTables.localPrefs,
    {'key': '$kPhotoGatePrefix$id', 'value': '$n'},
  );

  Future<int> gates() async => (await h.db.query(
    LocalTables.localPrefs,
    where: "key LIKE 'photo_gate:%'",
  )).length;

  test(
    'cleared when the command photos are ready (even if the command is not applied)',
    () async {
      const exam = '0193a1b2-0000-7000-8000-000000000501';
      const student = '0193a1b2-0000-7000-8000-000000000101';
      const photo = '0193a1b2-0000-7000-8000-00000000f001';
      h.fake.seedEntity('students', {'id': student, 'name': 'ي'});
      h.fake.seedEntity('exams', {'id': exam, 'groupId': null, 'title': 't'});
      await h.db.insert(LocalTables.answerPhotos, {
        'photo_id': photo,
        'exam_id': exam,
        'student_id': student,
        'bytes': Uint8List.fromList([1, 2, 3, 4]),
        'content_type': 'image/jpeg',
        'uploaded': 0,
      });
      await h.outbox.enqueue('student.create', {
        ...studentPayload(1),
        'photoIds': [photo],
      });
      h.fake.failNext(route: '/exams/*', status: 503);
      final held = await h.engine.flush();
      expect(held.blockedOnPhotos, isTrue);
      expect(await gates(), 1);
      // The photo uploads; the server answers retry, so the command stays queued.
      h.fake.retryFromIndex(0);
      await h.engine.flush();
      expect(await h.outbox.count(), 1);
      expect(await gates(), 0);
    },
  );

  test('cleared on Outbox.release', () async {
    final id = await h.outbox.enqueue('student.create', studentPayload(1));
    await h.db.update(LocalTables.outbox, {'quarantined': 1});
    await gate(id);
    await h.outbox.release(id);
    expect(await gates(), 0);
  });

  test('cleared on expiry, kept for a live command', () async {
    final old = await h.outbox.enqueue(
      'student.create',
      studentPayload(1),
      now: h.fake.now.subtract(const Duration(days: 100)),
    );
    final live = await h.outbox.enqueue('student.create', studentPayload(2));
    await gate(old);
    await gate(live);
    expect(await h.outbox.expireStale(), 1);
    final left = await h.db.query(
      LocalTables.localPrefs,
      where: "key LIKE 'photo_gate:%'",
    );
    expect(left.single['key'], '$kPhotoGatePrefix$live');
  });

  test('cleared on dropAllForLogout', () async {
    final a = await h.outbox.enqueue('student.create', studentPayload(1));
    final b = await h.outbox.enqueue('payment.record', {'amount': '1.00'});
    await gate(a);
    await gate(b);
    await h.db.insert(LocalTables.localPrefs, {'key': 'other', 'value': '1'});
    expect(await h.outbox.dropAllForLogout(h.fake.now), 2);
    expect(await gates(), 0);
    expect(
      await h.db.query(LocalTables.localPrefs, where: "key = 'other'"),
      hasLength(1),
    );
  });

  test('cleared on supersedeUnsent', () async {
    final a = await h.outbox.enqueue('student.create', studentPayload(1));
    await gate(a);
    expect(await h.outbox.supersedeUnsent((e) => e.commandId == a), 1);
    expect(await gates(), 0);
  });
}
