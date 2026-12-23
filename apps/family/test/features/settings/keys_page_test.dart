import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_api/testing.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_family/app/app.dart';
import 'package:mudarris_family/app/di.dart';
import 'package:mudarris_family/core/labels.dart';
import 'package:mudarris_family/data/child_groups.dart';
import 'package:mudarris_family/data/db.dart';
import 'package:mudarris_family/data/etag_cache.dart';
import 'package:mudarris_family/data/family_read_repository.dart';
import 'package:mudarris_family/data/keyring_store.dart';
import 'package:mudarris_family/features/notifications/unseen_totals.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../home/home_fixtures.dart';
import '../month/month_harness.dart';
import '../notifications/notifications_harness.dart';

// 2026-12-03 10:00 UTC, stored as a UTC timestamp.
final _added = DateTime.utc(2026, 12, 3, 10).millisecondsSinceEpoch;

typedef _S = ({
  FamilyScope scope,
  String student,
  String tenant,
  Map<String, Object?> bodies,
});

_S _s(FamilyScope scope, String student, String tenant, int unseen) => (
  scope: scope,
  student: student,
  tenant: tenant,
  bodies: {
    inboxPath: notePage([for (var i = 0; i < unseen; i++) note('$tenant$i')]),
    '/family/home': scope == FamilyScope.parent
        ? parentHomeJson()
        : studentHomeJson(),
    '/family/teacher': teacherJson(),
  },
);

Future<NotesBoot> _boot(WidgetTester t, List<_S> specs) async {
  t.view.physicalSize = const Size(800, 3000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  late NotesBoot b;
  await t.runAsync(() async {
    b = await bootNotes(specs);
    for (final e in b.entries) {
      await getIt<Database>().update(
        'keys',
        {'added_at': _added},
        where: 'entry_id = ?',
        whereArgs: [e.entryId],
      );
    }
    await getIt<UnseenTotals>().reload();
  });
  return b;
}

Future<void> _open(WidgetTester t, String path) async {
  await t.pumpWidget(FamilyApp(router: getIt<GoRouter>()));
  getIt<GoRouter>().go(path);
  await settleMonth(t);
}

Future<void> _tapKey(WidgetTester t, String key) async {
  await t.tap(find.byKey(Key(key)));
  await settleMonth(t);
}

Iterable<FakeFamilyRequest> _deletes(NotesBoot b) =>
    b.fake.requests.where((r) => r.method == 'DELETE');

class _HangingDelete extends http.BaseClient {
  _HangingDelete(this.inner);
  final http.Client inner;
  final hung = Completer<http.StreamedResponse>();
  var deletes = 0;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest r) {
    if (r.method == 'DELETE') {
      deletes++;
      return hung.future;
    }
    return inner.send(r);
  }
}

void main() {
  setUp(() async => resetDependencies());
  tearDown(() async => resetDependencies());

  // Two keys of one child (same name) at two teachers, plus another child.
  List<_S> twoKeys() => [
    _s(FamilyScope.parent, 'عمر', 'أ. سامي', 2),
    _s(FamilyScope.student, 'عمر', 'أ. منى', 1),
  ];

  testWidgets('lists every key: child, teacher, scope and date added', (
    t,
  ) async {
    final b = await _boot(t, twoKeys());
    await _open(t, '/settings/keys');
    expect(find.text('عمر'), findsNWidgets(2));
    expect(find.text('أ. سامي'), findsOneWidget);
    expect(find.text('أ. منى'), findsOneWidget);
    expect(find.text(modeParentLabel), findsOneWidget);
    expect(find.text(modeStudentLabel), findsOneWidget);
    expect(
      find.byKey(Key('key-date-${b.entries.first.entryId}')),
      findsOneWidget,
    );
    expect(find.text('3 ديسمبر 2026'), findsNWidgets(2));
    expect(find.text(lostPhoneHelp), findsOneWidget);
  });

  testWidgets('remove asks first; cancel keeps everything', (t) async {
    final b = await _boot(t, twoKeys());
    await _open(t, '/settings/keys');
    await _tapKey(t, 'key-remove-${b.entries.first.entryId}');
    expect(find.text(keyRemoveConfirmTitle), findsOneWidget);
    await _tapKey(t, 'key-remove-cancel');
    expect(find.text(keyRemoveConfirmTitle), findsNothing);
    expect(_deletes(b), isEmpty);
    final kr = getIt<KeyringStore>();
    expect((await t.runAsync(kr.entries))!, hasLength(2));
    expect(find.byType(MaterialApp), findsOneWidget);
  });

  testWidgets('remove: DELETE push-token with that token, local cleanup, '
      'group stays while another entry remains', (t) async {
    final b = await _boot(t, twoKeys());
    final kr = getIt<KeyringStore>();
    final gone = b.entries[0];
    final kept = b.entries[1];
    expect(gone.groupId, kept.groupId);
    final goneToken = (await t.runAsync(() => kr.token(gone.entryId)))!;
    final keptToken = (await t.runAsync(() => kr.token(kept.entryId)))!;
    await t.runAsync(() async {
      await kr.setPushRegistered(gone.entryId);
      final cache = EtagCache(getIt<Database>());
      await cache.write(
        gone.entryId,
        '/family/home',
        {'a': 1},
        '"e"',
        DateTime.utc(2026),
      );
      await cache.write(
        kept.entryId,
        '/family/home',
        {'a': 1},
        '"e"',
        DateTime.utc(2026),
      );
    });
    await _open(t, '/settings/keys');
    await _tapKey(t, 'key-remove-${gone.entryId}');
    await _tapKey(t, 'key-remove-confirm');

    final del = _deletes(b).toList();
    expect(del, hasLength(1));
    expect(del.single.path, '/family/push-token');
    expect(del.single.authToken, goneToken);
    expect(await t.runAsync(() => kr.token(gone.entryId)), isNull);
    expect(await t.runAsync(() => kr.byId(gone.entryId)), isNull);
    expect(await t.runAsync(() => kr.token(kept.entryId)), keptToken);
    final db = getIt<Database>();
    final cache = (await t.runAsync(() => db.query('http_cache')))!;
    expect(cache.map((r) => r['entry_id']), isNot(contains(gone.entryId)));
    expect(cache.map((r) => r['entry_id']), contains(kept.entryId));
    final groups = (await t.runAsync(() => getIt<ChildGroups>().groups()))!;
    expect(groups, hasLength(1));
    expect(groups.single.entries.map((e) => e.entryId), [kept.entryId]);
    // UnseenTotals forgot the removed key (2 unseen) and kept the other (1).
    expect(getIt<UnseenTotals>().value, 1);
    // Only the removed row left the list; no expiry message.
    expect(find.byKey(Key('key-remove-${gone.entryId}')), findsNothing);
    expect(find.byKey(Key('key-remove-${kept.entryId}')), findsOneWidget);
    expect(find.textContaining('انتهت صلاحية'), findsNothing);
  });

  testWidgets('a DELETE that never completes does not hold the removal; a '
      'second remove sends no second DELETE', (t) async {
    late _HangingDelete hang;
    late NotesBoot b;
    t.view.physicalSize = const Size(800, 3000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.runAsync(
      () async => b = await bootNotes(
        twoKeys(),
        wrapClient: (c) => hang = _HangingDelete(c),
      ),
    );
    final id = b.entries.first.entryId;
    final reads = getIt<FamilyReadRepository>();
    await t.runAsync(() async {
      await reads.removeKey(id).timeout(const Duration(seconds: 2));
      await reads.removeKey(id).timeout(const Duration(seconds: 2));
    });
    expect(await t.runAsync(() => getIt<KeyringStore>().byId(id)), isNull);
    expect(await t.runAsync(() => getIt<KeyringStore>().token(id)), isNull);
    expect(hang.deletes, 1);
  });

  testWidgets(
    'a failing DELETE does not block the removal (it is queued for the next open)',
    (t) async {
      final b = await _boot(t, twoKeys());
      b.fake.force('/family/push-token', 500);
      final id = b.entries.first.entryId;
      await _open(t, '/settings/keys');
      await _tapKey(t, 'key-remove-$id');
      await _tapKey(t, 'key-remove-confirm');
      expect(_deletes(b), hasLength(1));
      expect(await t.runAsync(() => getIt<KeyringStore>().byId(id)), isNull);
    },
  );

  testWidgets('removing the last entry of a child removes the group and '
      'returns to the welcome page', (t) async {
    final b = await _boot(t, [_s(FamilyScope.parent, 'عمر', 'أ. سامي', 0)]);
    await _open(t, '/settings/keys');
    await _tapKey(t, 'key-remove-${b.entries.single.entryId}');
    await _tapKey(t, 'key-remove-confirm');
    final groups = (await t.runAsync(() => getIt<ChildGroups>().groups()))!;
    expect(groups, isEmpty);
    expect(
      getIt<GoRouter>().routerDelegate.currentConfiguration.uri.path,
      '/welcome',
    );
  });

  testWidgets('through the shell: gear, keys, remove (root dialog pops with '
      'its own context)', (t) async {
    final b = await _boot(t, twoKeys());
    await _open(t, '/child/${b.entries.first.groupId}');
    await t.tap(find.byTooltip(shellSettings));
    await settleMonth(t);
    await _tapKey(t, 'settings-open-keys');
    await _tapKey(t, 'key-remove-${b.entries[1].entryId}');
    await _tapKey(t, 'key-remove-confirm');
    expect(find.text(keyRemoveConfirmTitle), findsNothing);
    expect(find.byKey(const Key('keys-list')), findsOneWidget);
    expect(
      (await t.runAsync(() => getIt<KeyringStore>().entries()))!,
      hasLength(1),
    );
    // Still inside the app: the keys page is on top of settings.
    expect(
      getIt<GoRouter>()
          .routerDelegate
          .currentConfiguration
          .last
          .matchedLocation,
      '/settings/keys',
    );
  });

  testWidgets('settings links to keys, notifications and about; theme is '
      'informational only', (t) async {
    await _boot(t, [_s(FamilyScope.parent, 'عمر', 'أ. سامي', 0)]);
    await _open(t, '/settings');
    expect(find.text(settingsTheme), findsOneWidget);
    expect(find.text(settingsThemeSystem), findsOneWidget);
    expect(find.byType(Switch), findsNothing);
    await _tapKey(t, 'settings-open-notifications');
    expect(
      getIt<GoRouter>()
          .routerDelegate
          .currentConfiguration
          .last
          .matchedLocation,
      '/notifications',
    );
    getIt<GoRouter>().pop();
    await settleMonth(t);
    await _tapKey(t, 'settings-open-about');
    expect(find.byType(Scaffold), findsWidgets);
    expect(find.text(aboutPrivacy), findsOneWidget);
  });

  testWidgets('about: version, name, privacy note and lost-phone help', (
    t,
  ) async {
    PackageInfo.setMockInitialValues(
      appName: 'x',
      packageName: 'online.mudarris.family',
      version: '1.4.2',
      buildNumber: '7',
      buildSignature: '',
    );
    await _boot(t, [_s(FamilyScope.parent, 'عمر', 'أ. سامي', 0)]);
    await _open(t, '/settings/about');
    expect(find.byType(MdLogo), findsOneWidget);
    expect(
      find.text(
        'لا يوجد حساب ولا كلمة مرور. كل كود يفتح بيانات طالب واحد عند مدرس واحد فقط.',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'في حالة تغيير الهاتف: امسح الكروت مرة أخرى أو اطلب من كل مدرس إرسال الكود.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('1.4.2'), findsOneWidget);
  });
}
