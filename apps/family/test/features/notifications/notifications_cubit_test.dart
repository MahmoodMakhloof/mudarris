import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_family/app/di.dart';
import 'package:mudarris_family/data/family_read_repository.dart';
import 'package:mudarris_family/data/keyring_store.dart';
import 'package:mudarris_family/features/notifications/notifications_cubit.dart';
import 'package:mudarris_family/features/notifications/unseen_totals.dart';

import 'notifications_harness.dart';

const _q = '$inboxPath?limit=30';

NotificationsCubit _cubit({Future<bool> Function(String)? recheck}) =>
    NotificationsCubit(
      reads: getIt<FamilyReadRepository>(),
      keyring: getIt<KeyringStore>(),
      api: getIt<FamilyApi>(),
      recheckScope: recheck ?? (_) async => false,
    );

typedef _Spec = ({
  FamilyScope scope,
  String student,
  String tenant,
  Map<String, Object?> bodies,
});

_Spec _spec(
  FamilyScope scope,
  String student,
  String tenant,
  Map<String, Object?> bodies,
) => (scope: scope, student: student, tenant: tenant, bodies: bodies);

Future<NotificationsState> _ready(
  NotificationsCubit c,
  bool Function(NotificationsState) test,
) => until(c.stream, c.state, test);

List<String> _ids(NotificationsState s) => [for (final i in s.items) i.n.id];

void main() {
  setUp(() async => resetDependencies());
  tearDown(() async => resetDependencies());

  test(
    'two keys merge newest first, each item tagged with child and teacher',
    () async {
      final b = await bootNotes([
        _spec(FamilyScope.parent, 'عمر', 'أ. سامي', {
          _q: notePage([
            note('a2', at: '2026-12-10T12:00:00.000Z'),
            note('a1', at: '2026-12-10T09:00:00.000Z'),
          ]),
        }),
        _spec(FamilyScope.student, 'سلمى', 'أ. منى', {
          _q: notePage([
            note('b2', at: '2026-12-10T11:00:00.000Z'),
            note('b1', at: '2026-12-10T10:00:00.000Z'),
          ]),
        }),
      ]);
      final c = _cubit();
      final s = await _ready(c, (s) => s.items.length == 4);
      expect(_ids(s), ['a2', 'b2', 'b1', 'a1']);
      expect(s.items.map((i) => i.entry.studentName), [
        'عمر',
        'سلمى',
        'سلمى',
        'عمر',
      ]);
      expect(s.items.map((i) => i.entry.tenantName), [
        'أ. سامي',
        'أ. منى',
        'أ. منى',
        'أ. سامي',
      ]);
      expect(s.items.first.entry.entryId, b.entries.first.entryId);
      await c.close();
    },
  );

  test(
    'ties break by id descending, then by key order, whatever arrives first',
    () async {
      const t = '2026-12-10T10:00:00.000Z';
      await bootNotes([
        _spec(FamilyScope.parent, 'عمر', 'أ', {
          _q: notePage([
            note('id-b', at: t),
            note('same', at: t),
            note('id-a', at: t),
          ]),
        }),
        _spec(FamilyScope.student, 'سلمى', 'ب', {
          _q: notePage([note('id-c', at: t), note('same', at: t)]),
        }),
      ]);
      final c = _cubit();
      final s = await _ready(c, (s) => s.items.length == 5);
      expect(_ids(s), ['same', 'same', 'id-c', 'id-b', 'id-a']);
      expect(
        s.items.take(2).map((i) => i.entry.tenantName),
        ['أ', 'ب'],
        reason: 'equal id and time: the key added first goes first',
      );
      await c.close();
    },
  );

  test(
    'opening sends exactly one seen per key with that key newest id',
    () async {
      final b = await bootNotes([
        _spec(FamilyScope.parent, 'عمر', 'أ', {
          _q: notePage([
            note('a2', at: '2026-12-10T12:00:00.000Z'),
            note('a1', at: '2026-12-10T09:00:00.000Z'),
          ]),
        }),
        _spec(FamilyScope.student, 'سلمى', 'ب', {
          _q: notePage([note('b1', at: '2026-12-10T10:00:00.000Z')]),
        }),
        // A key with nothing visible sends no seen.
        _spec(FamilyScope.student, 'كريم', 'ج', {_q: notePage(const [])}),
      ]);
      final c = _cubit();
      await _ready(c, (s) => s.items.length == 3);
      await settle();
      expect(b.posts(), hasLength(2));
      expect(b.seenBodies(), unorderedEquals(['a2', 'b1']));
      final tokenA = await getIt<KeyringStore>().token(b.entries[0].entryId);
      final tokenB = await getIt<KeyringStore>().token(b.entries[1].entryId);
      expect(
        b.posts().map((r) => r.authToken),
        unorderedEquals([tokenA, tokenB]),
      );
      // Pull to refresh does not send another one.
      await c.refresh();
      await settle();
      expect(b.posts(), hasLength(2));
      await c.close();
    },
  );

  test('a seen that answers 404 is ignored silently', () async {
    final b = await bootNotes([
      _spec(FamilyScope.parent, 'عمر', 'أ', {
        _q: notePage([note('a1')]),
      }),
    ]);
    b.fake.force('$inboxPath/seen', 404);
    final c = _cubit();
    final s = await _ready(c, (s) => s.items.length == 1);
    await settle();
    expect(b.posts(), hasLength(1));
    expect(c.state.error, isNull);
    expect(_ids(c.state), ['a1']);
    expect(s.items.single.entry.entryId, b.entries.single.entryId);
    expect(await getIt<KeyringStore>().entries(), hasLength(1));
    await c.close();
  });

  test('a 401 on seen drops only that key; the other keeps working', () async {
    final b = await bootNotes([
      _spec(FamilyScope.parent, 'عمر', 'أ', {
        _q: notePage([note('a1', at: '2026-12-10T12:00:00.000Z')]),
      }),
      _spec(FamilyScope.student, 'سلمى', 'ب', {
        _q: notePage([note('b1', at: '2026-12-10T10:00:00.000Z')]),
      }),
    ]);
    final tokenA = await getIt<KeyringStore>().token(b.entries[0].entryId);
    b.fake.force('$inboxPath/seen', 401, token: tokenA);
    final c = _cubit();
    await _ready(c, (s) => s.items.length == 2);
    final s = await _ready(c, (s) => s.items.length == 1);
    expect(_ids(s), ['b1']);
    final left = await getIt<KeyringStore>().entries();
    expect(left.map((e) => e.entryId), [b.entries[1].entryId]);
    expect(b.seenBodies(), unorderedEquals(['a1', 'b1']));
    await c.close();
  });

  test('a 401 on the list drops only that key', () async {
    final b = await bootNotes([
      _spec(FamilyScope.parent, 'عمر', 'أ', {
        _q: notePage([note('a1')]),
      }),
      _spec(FamilyScope.student, 'سلمى', 'ب', {
        _q: notePage([note('b1')]),
      }),
    ]);
    final tokenA = await getIt<KeyringStore>().token(b.entries[0].entryId);
    b.fake.revokeDevice(tokenA!);
    final c = _cubit();
    final s = await _ready(c, (s) => _ids(s).join() == 'b1' && !s.refreshing);
    expect(_ids(s), ['b1']);
    expect(await getIt<KeyringStore>().entries(), hasLength(1));
    await c.close();
  });

  test(
    'paging: before is that key last id verbatim, only keys with a next',
    () async {
      final b = await bootNotes([
        _spec(FamilyScope.parent, 'عمر', 'أ', {
          _q: notePage([
            note('a3', at: '2026-12-10T12:00:00.000Z'),
            note('a2', at: '2026-12-10T11:00:00.000Z'),
          ], next: 'a2'),
          '$inboxPath?before=a2&limit=30': notePage([
            note('a1', at: '2026-12-10T09:00:00.000Z'),
          ]),
        }),
        _spec(FamilyScope.student, 'سلمى', 'ب', {
          _q: notePage([note('b2', at: '2026-12-10T10:30:00.000Z')]),
        }),
      ]);
      final c = _cubit();
      final first = await _ready(c, (s) => s.items.length == 3);
      expect(first.hasMore, isTrue);
      c.loadMore();
      final s = await _ready(c, (s) => s.items.length == 4);
      expect(_ids(s), ['a3', 'a2', 'b2', 'a1']);
      expect(s.hasMore, isFalse);
      final before = [
        for (final p in b.paths(inboxPath).where((p) => p.contains('before')))
          Uri.parse(p).queryParameters['before'],
      ];
      expect(before, ['a2'], reason: 'one page request, from key A only');
      await c.close();
    },
  );

  test('the unseen total is the sum over the keys', () async {
    await bootNotes([
      _spec(FamilyScope.parent, 'عمر', 'أ', {
        _q: notePage([note('a1')], unseen: 3),
      }),
      _spec(FamilyScope.student, 'سلمى', 'ب', {
        _q: notePage([note('b1')], unseen: 4),
      }),
    ]);
    final c = _cubit();
    final s = await _ready(c, (s) => s.items.length == 2);
    expect(s.unseen, 7);
    await c.close();
    final totals = UnseenTotals(
      reads: getIt<FamilyReadRepository>(),
      keyring: getIt<KeyringStore>(),
    );
    await totals.reload();
    final v = await until(totals.stream, totals.value, (v) => v == 7);
    expect(v, 7);
    await totals.dispose();
  });

  test(
    'P4-15d: a body that does not decode asks the scope re-check once',
    () async {
      await bootNotes([
        _spec(FamilyScope.parent, 'عمر', 'أ', {
          _q: {'garbage': true},
        }),
        _spec(FamilyScope.student, 'سلمى', 'ب', {
          _q: notePage([note('b1')]),
        }),
      ]);
      final asked = <String>[];
      final c = _cubit(
        recheck: (id) async {
          asked.add(id);
          return false;
        },
      );
      await _ready(c, (s) => s.items.length == 1);
      await settle();
      expect(asked, hasLength(1));
      expect(await getIt<KeyringStore>().entries(), hasLength(2));
      await c.close();
    },
  );

  test(
    'a payment_recorded item is dropped for a non-parent key only',
    () async {
      await bootNotes([
        _spec(FamilyScope.parent, 'عمر', 'أ', {
          _q: notePage([note('a1', kind: 'payment_recorded')]),
        }),
        _spec(FamilyScope.student, 'سلمى', 'ب', {
          _q: notePage([
            note('b1', kind: 'payment_recorded'),
            note('b2', at: '2026-12-09T10:00:00.000Z'),
          ]),
        }),
      ]);
      final c = _cubit();
      final s = await _ready(c, (s) => s.items.length == 2);
      expect(_ids(s), ['a1', 'b2']);
      await c.close();
    },
  );

  test(
    'a key dropped while others wait: the survivors still get their seen',
    () async {
      final b = await bootNotes([
        _spec(FamilyScope.parent, 'عمر', 'أ', {
          _q: notePage([note('a1')]),
        }),
        _spec(FamilyScope.student, 'سلمى', 'ب', {
          _q: notePage([note('b1')]),
        }),
      ]);
      final tokenA = await getIt<KeyringStore>().token(b.entries[0].entryId);
      // A answers slowly: B settles first, then A's 401 drops it.
      b.fake.revokeDevice(tokenA!);
      final c = _cubit();
      await _ready(c, (s) => _ids(s).join() == 'b1');
      await settle(400);
      expect(b.seenBodies(), ['b1']);
      await c.close();
    },
  );

  test('P4-403: a 403 on seen asks the scope re-check once', () async {
    final b = await bootNotes([
      _spec(FamilyScope.parent, 'عمر', 'أ', {
        _q: notePage([note('a1')]),
      }),
    ]);
    b.fake.force('$inboxPath/seen', 403);
    final asked = <String>[];
    final c = _cubit(
      recheck: (id) async {
        asked.add(id);
        return false;
      },
    );
    await _ready(c, (s) => s.items.length == 1);
    await settle(400);
    expect(asked, [b.entries.single.entryId]);
    expect(await getIt<KeyringStore>().entries(), hasLength(1));
    await c.close();
  });
}
