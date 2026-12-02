import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/data/session/session_outbox.dart';
import 'package:mudarris_teacher/data/sync/command_specs.dart';
import 'package:mudarris_teacher/data/sync/outbox.dart';

import 'harness.dart';

void main() {
  late Harness h;
  setUp(() async => h = await Harness.create());
  tearDown(() => h.db.close());

  test('enqueue persists the row and applies it locally in one transaction', () async {
    final id = await h.outbox.enqueue('student.create', studentPayload(1));
    expect(id, matches(RegExp(r'^[0-9a-f-]{36}$')));
    expect(await h.outbox.count(), 1);
    final e = (await h.outbox.pending()).single;
    expect(e.commandId, id);
    expect(e.type, 'student.create');
    expect(e.sentAt, isNull);
    expect(e.clientTs, matches(RegExp(r'\+\d\d:\d\d$')));
    expect(await h.effects(), 1);
  });

  test('a failing applyLocal rolls the outbox row back', () async {
    final specs = {
      'student.create': CommandSpec(
        type: 'student.create',
        labelAr: 'x',
        applyLocal: (tx, p, id) async => throw StateError('boom'),
      ),
    };
    final o = Outbox(h.db, specs: specs);
    await expectLater(
      o.enqueue('student.create', studentPayload(1)),
      throwsStateError,
    );
    expect(await o.count(), 0);
  });

  test('an unregistered type is refused', () async {
    expect(
      () => h.outbox.enqueue('nope.nothing', {}),
      throwsArgumentError,
    );
  });

  test('supersedeUnsent never deletes a row that has sent_at', () async {
    final a = await h.outbox.enqueue('student.create', studentPayload(1));
    await h.outbox.enqueue('student.create', studentPayload(2));
    await h.db.update(
      LocalTables.outbox,
      {'sent_at': 1},
      where: 'command_id = ?',
      whereArgs: [a],
    );
    final n = await h.outbox.supersedeUnsent((_) => true);
    expect(n, 1);
    final left = await h.outbox.pending();
    expect(left.single.commandId, a);
  });

  test('commandLabelAr reads the registry, with a fallback', () {
    expect(commandLabelAr('student.create', specs: testSpecs()), isNot(contains('إجراء')));
    expect(commandLabelAr('zzz.unknown', specs: testSpecs()), 'إجراء (zzz.unknown)');
  });

  test('enqueue before the 90 days: payment.record is exempt from expiry', () async {
    final old = h.fake.now.subtract(const Duration(days: 91));
    await h.outbox.enqueue('payment.record', {'x': 1}, now: old);
    await h.outbox.enqueue('student.create', studentPayload(1), now: old);
    expect(await h.outbox.expireStale(), 1);
    final left = await h.outbox.pending();
    expect(left.single.type, 'payment.record');
    final log = await h.log();
    expect(log.single['status'], 'expired');
  });

  test('dropAllForLogout logs every row as dropped', () async {
    await h.outbox.enqueue('payment.record', {'x': 1});
    await h.outbox.enqueue('student.create', studentPayload(1));
    expect(await h.outbox.dropAllForLogout(h.fake.now), 2);
    expect(await h.outbox.count(), 0);
    expect((await h.log()).map((r) => r['status']), ['dropped', 'dropped']);
  });

  test('OutboxEntry is a PendingCommand for the session layer', () async {
    await h.outbox.enqueue('student.create', studentPayload(1));
    final List<PendingCommand> p = await h.outbox.pending();
    expect(p.single.type, 'student.create');
    expect(newId(), isNotEmpty);
  });
}
