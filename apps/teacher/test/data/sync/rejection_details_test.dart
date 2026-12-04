import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/features/sync/sync_controls.dart';

import 'harness.dart';

void main() {
  late Harness h;
  setUp(() async => h = await Harness.create());
  tearDown(() => h.db.close());

  test(
    'a plan-limit rejection keeps its details on the command_log row',
    () async {
      await h.outbox.enqueue('student.create', studentPayload(1));
      h.hooks.rewrite = (b) => {
        ...b,
        'results': [
          for (final r in b['results'] as List)
            {
              ...(r as Map<String, dynamic>),
              'status': 'rejected',
              'code': 'plan_limit_reached',
              'details': {'resource': 'student', 'limit': 120, 'used': 120},
            },
        ],
      };
      await h.engine.flush();
      final row = (await h.db.query('command_log')).single;
      expect(row['code'], 'plan_limit_reached');
      expect(jsonDecode(row['details']! as String), {
        'resource': 'student',
        'limit': 120,
        'used': 120,
      });

      final snap = await DbSyncControls(
        db: h.db,
        outbox: h.outbox,
        readStatus: h.engine.currentStatus,
        statuses: const Stream.empty(),
        syncNow: () async {},
        refreshStatus: h.engine.refreshStatus,
      ).snapshot();
      expect(snap.log.single.details, {
        'resource': 'student',
        'limit': 120,
        'used': 120,
      });
    },
  );

  test('a rejection without details leaves the column null', () async {
    await h.outbox.enqueue('student.create', studentPayload(1));
    h.hooks.rewrite = (b) => {
      ...b,
      'results': [
        for (final r in b['results'] as List)
          {
            ...(r as Map<String, dynamic>),
            'status': 'rejected',
            'code': 'forbidden',
          },
      ],
    };
    await h.engine.flush();
    expect((await h.db.query('command_log')).single['details'], isNull);
  });
}
