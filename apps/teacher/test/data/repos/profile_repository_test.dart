import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_api/testing.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/data/repos/profile_repository.dart';
import 'package:mudarris_teacher/data/sync/command_specs.dart';
import 'package:mudarris_teacher/data/sync/outbox.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../support/eventually.dart';
import '../../support/ffi_db_opener.dart';

Map<String, dynamic> feedProfile() => {
  'id': 't1',
  'displayName': 'سامي',
  'honorific': 'mister',
  'gender': 'male',
  'subjects': ['math'],
  'gradesTaught': ['1st_secondary'],
  'timezone': 'Africa/Cairo',
  'currency': 'EGP',
  'contactPhone': null,
  'slogan': null,
  'bio': null,
  'registrationOpen': true,
  'dailySummaryEnabled': false,
  'dailySummaryHour': 20,
  'quietHoursStart': null,
  'quietHoursEnd': null,
  'billing': {
    'mode': 'monthly',
    'billDay': 1,
    'halfMonthThreshold': 15,
    'graceDays': 0,
    'siblingDiscountPercent': '0.00',
    'exemptionReasons': <Object>[],
  },
};

void main() {
  late Database db;
  late Outbox outbox;
  late ProfileRepository repo;
  late FakeApi fake;
  late ProfileApi api;

  Future<void> seedProfile([Map<String, dynamic>? data]) async {
    final spec = feedTableFor('teacher_profiles')!;
    final d = data ?? feedProfile();
    await db.insert(spec.table, spec.toRow('t1', d));
  }

  setUp(() async {
    fake = FakeApi();
    db = await FfiDbOpener().open('t1');
    outbox = Outbox(db, specs: profileSpecs);
    final open = ApiClient(baseUrl: fake.baseUrl, http: fake.client);
    final auth = StaffAuthApi(open);
    final s = await auth.login(FakeApi.ownerEmail, FakeApi.ownerPassword);
    final tokens = StaffTokenManager(
      store: MemoryRefreshTokenStore(),
      refresh: StaffAuthApi(open).refresh,
    );
    await tokens.setSession(s.tokens);
    final authed = ApiClient(
      baseUrl: fake.baseUrl,
      http: fake.client,
      tokens: tokens,
    );
    api = ProfileApi(authed);
    repo = ProfileRepository(db: db, outbox: outbox, api: api);
  });
  tearDown(() => db.close());

  Future<Map<String, dynamic>> lastPayload() async {
    final e = (await outbox.pending()).last;
    return e.payloadMap;
  }

  Future<Map<String, dynamic>> storedData() async {
    final r = await db.query('teacher_profiles');
    return (jsonDecode(r.single['data']! as String) as Map)
        .cast<String, dynamic>();
  }

  test('the specs are registered in kCommandSpecs with Arabic labels', () {
    for (final t in ['profile.patch', 'teacher_link.set', 'teacher_link.delete']) {
      expect(kCommandSpecs[t], isNotNull, reason: t);
      expect(kCommandSpecs[t]!.labelAr, isNotEmpty);
      expect(kCommandSpecs[t]!.permission, 'manage_settings');
    }
  });

  group('patch', () {
    test('billDay enqueues flat fields and projects billing.billDay', () async {
      await seedProfile();
      await repo.patch({'billDay': 25});
      final e = (await outbox.pending()).single;
      expect(e.type, 'profile.patch');
      expect(e.payload, '{"fields":{"billDay":25}}');
      expect((await storedData())['billing']['billDay'], 25);
      final row = await repo.watch().first;
      expect(row!.billing.billDay, 25);
      expect(row.displayName, 'سامي');
    });

    test('billingMode nests as billing.mode, other fields stay flat', () async {
      await seedProfile();
      await repo.patch({
        'billingMode': 'per_session',
        'slogan': 'تفوق',
        'graceDays': 3,
      });
      expect(await lastPayload(), {
        'fields': {
          'billingMode': 'per_session',
          'slogan': 'تفوق',
          'graceDays': 3,
        },
      });
      final d = await storedData();
      expect(d['billing']['mode'], 'per_session');
      expect(d['billing']['graceDays'], 3);
      expect(d['slogan'], 'تفوق');
      expect(d.containsKey('billingMode'), isFalse);
    });

    test('siblingDiscountPercent is a JSON number, stored as a 2-decimal string', () async {
      await seedProfile();
      await repo.patch({'siblingDiscountPercent': '١٢٫٥'});
      final p = (await lastPayload())['fields'] as Map;
      expect(p['siblingDiscountPercent'], isA<num>());
      expect(p['siblingDiscountPercent'], 12.5);
      expect((await storedData())['billing']['siblingDiscountPercent'], '12.50');
    });

    test('siblingDiscountPercent rejects more than 2 decimals and out of range', () async {
      await seedProfile();
      expect(() => repo.patch({'siblingDiscountPercent': '12.555'}), throwsArgumentError);
      expect(() => repo.patch({'siblingDiscountPercent': 101}), throwsArgumentError);
      expect(() => repo.patch({'siblingDiscountPercent': 'abc'}), throwsArgumentError);
      expect(await outbox.count(), 0);
    });

    test('contactPhone is canonicalised; empty means null', () async {
      await seedProfile();
      await repo.patch({'contactPhone': '+٢٠١٠١٢٣٤٥٦٧٨'});
      expect(((await lastPayload())['fields'] as Map)['contactPhone'], '01012345678');
      await repo.patch({'contactPhone': ' '});
      expect(((await lastPayload())['fields'] as Map)['contactPhone'], isNull);
      expect(() => repo.patch({'contactPhone': '123'}), throwsArgumentError);
    });

    test('unknown keys and an empty map are refused (the schema is strict)', () async {
      await seedProfile();
      expect(() => repo.patch({'billing': {'billDay': 2}}), throwsArgumentError);
      expect(() => repo.patch({'slug': 'x'}), throwsArgumentError);
      expect(() => repo.patch({}), throwsArgumentError);
      expect(await outbox.count(), 0);
    });

    test('applyLocal is idempotent and never clobbers other authoritative fields', () async {
      await seedProfile();
      await repo.patch({'billDay': 25});
      // The feed delivers a newer authoritative row (device B renamed the teacher).
      final spec = feedTableFor('teacher_profiles')!;
      final b = feedProfile()..['displayName'] = 'سامي ٢';
      await db.insert(spec.table, spec.toRow('t1', b),
          conflictAlgorithm: ConflictAlgorithm.replace);
      final e = (await outbox.pending()).single;
      for (var i = 0; i < 2; i++) {
        await db.transaction((tx) => profileSpecs['profile.patch']!
            .applyLocal(tx, e.payloadMap, e.commandId));
      }
      final d = await storedData();
      expect(d['displayName'], 'سامي ٢');
      expect(d['billing']['billDay'], 25);
      expect((await db.query('teacher_profiles')).length, 1);
    });

    test('applyLocal with no profile row yet does nothing and does not throw', () async {
      await repo.patch({'billDay': 25});
      expect(await db.query('teacher_profiles'), isEmpty);
      expect(await outbox.count(), 1);
    });
  });

  group('links', () {
    test('setLink enqueues teacher_link.set and projects a pending row', () async {
      await repo.setLink('youtube', ' https://youtube.com/@x ');
      final e = (await outbox.pending()).single;
      expect(e.type, 'teacher_link.set');
      expect(e.payloadMap, {'platform': 'youtube', 'url': 'https://youtube.com/@x'});
      final r = (await db.query('teacher_links')).single;
      expect(r['platform'], 'youtube');
      expect(r[kPendingColumn], 1);
      expect(r[kPendingCommandColumn], e.commandId);
    });

    test('setLink on an existing platform updates in place (idempotent, one row)', () async {
      final spec = feedTableFor('teacher_links')!;
      await db.insert(
        spec.table,
        spec.toRow('L1', {'id': 'L1', 'platform': 'youtube', 'url': 'https://a.com', 'sortOrder': 2}),
      );
      await repo.setLink('youtube', 'https://b.com');
      final e = (await outbox.pending()).single;
      await db.transaction((tx) =>
          profileSpecs['teacher_link.set']!.applyLocal(tx, e.payloadMap, e.commandId));
      final rows = await db.query('teacher_links');
      expect(rows.length, 1);
      expect(rows.single['id'], 'L1');
      expect(rows.single[kPendingColumn], 0);
      final d = jsonDecode(rows.single['data']! as String) as Map;
      expect(d['url'], 'https://b.com');
      expect(d['sortOrder'], 2);
    });

    test('two queued sets keep the latest pending command id on the one row', () async {
      await repo.setLink('youtube', 'https://a.com');
      await repo.setLink('youtube', 'https://b.com');
      final pending = await outbox.pending();
      final rows = await db.query('teacher_links');
      expect(rows.length, 1);
      expect(rows.single[kPendingColumn], 1);
      expect(rows.single[kPendingCommandColumn], pending.last.commandId);
      expect((jsonDecode(rows.single['data']! as String) as Map)['url'], 'https://b.com');
    });

    test('a pending local row is never added next to an authoritative one', () async {
      final spec = feedTableFor('teacher_links')!;
      await db.insert(spec.table, spec.toRow('L1', {'id': 'L1', 'platform': 'x', 'url': 'https://a.com', 'sortOrder': 0}));
      await repo.setLink('x', 'https://b.com');
      await repo.setLink('x', 'https://c.com');
      final rows = await db.query('teacher_links');
      expect(rows.length, 1);
      expect(rows.single['id'], 'L1');
      expect(rows.single[kPendingColumn], 0);
    });
    test('setLink refuses a non-https url and an unknown platform', () async {
      expect(() => repo.setLink('youtube', 'http://x.com'), throwsArgumentError);
      expect(() => repo.setLink('myspace', 'https://x.com'), throwsArgumentError);
      expect(await outbox.count(), 0);
    });

    test('deleteLink enqueues teacher_link.delete and removes the row', () async {
      await repo.setLink('x', 'https://x.com/a');
      await repo.deleteLink('x');
      final pending = await outbox.pending();
      expect(pending.last.type, 'teacher_link.delete');
      expect(pending.last.payloadMap, {'platform': 'x'});
      expect(await db.query('teacher_links'), isEmpty);
    });
  });

  group('setSlug', () {
    test('returns the stored slug', () async {
      expect(await repo.setSlug('sami-math'), 'sami-math');
    });

    test('slug_taken and reserved surface as ApiException', () async {
      fake.takenSlugs.add('taken-one');
      await expectLater(
        repo.setSlug('taken-one'),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'slug_taken')),
      );
      await expectLater(
        repo.setSlug('admin'),
        throwsA(isA<ApiException>().having((e) => e.status, 'status', 400)),
      );
    });
  });

  test('watch emits the row, then follows own writes and external changes', () async {
    final ext = StreamController<void>.broadcast();
    final r = ProfileRepository(db: db, outbox: outbox, changes: ext.stream);
    final seen = <int?>[];
    final sub = r.watch().listen((p) => seen.add(p?.billing.billDay));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(seen, [null]);
    await seedProfile();
    ext.add(null);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await r.patch({'billDay': 7});
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(seen, [null, 1, 7]);
    await sub.cancel();
    await ext.close();
  });

  test('watchLinks emits the links, follows own set/delete', () async {
    final seen = <List<String>>[];
    final sub = repo.watchLinks().listen(
      (l) => seen.add([for (final x in l) '${x.platform.wire}=${x.url}']),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(seen, [<String>[]]);
    await repo.setLink('youtube', 'https://youtube.com/@x');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await repo.deleteLink('youtube');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(seen, [
      <String>[],
      ['youtube=https://youtube.com/@x'],
      <String>[],
    ]);
    await sub.cancel();
  });

  group('the page', () {
    test('its colour and its classes are fields like the others', () async {
      await seedProfile();
      await repo.patch({'accent': 'violet', 'pageShowSchedule': true});
      final p = (await repo.watch().first)!;
      expect(p.accent, 'violet');
      expect(p.pageShowSchedule, isTrue);
    });

    test('its address is known without the net once it was heard', () async {
      expect(await repo.knownSlug(), isNull);
      await repo.setSlug('ahmed-hassan');
      expect(await repo.knownSlug(), 'ahmed-hassan');
      fake.setOffline(true);
      expect(await repo.knownSlug(), 'ahmed-hassan');
      await expectLater(repo.currentSlug(), throwsA(isA<NetworkException>()));
    });

    test(
      'a picture goes up, shows at once, and is fetched by its version',
      () async {
        await seedProfile();
        await repo.setSlug('ahmed-hassan');
        expect(await repo.media(PageMedia.logo), isNull);

        final versions = <String?>[];
        final sub = repo.watch().listen((p) => versions.add(p?.logoVersion));
        final bytes = Uint8List.fromList([1, 2, 3]);
        await repo.setMedia(PageMedia.logo, bytes, 'image/png');
        expect(await repo.media(PageMedia.logo), bytes);
        final version = fake.media['logo']!.version;
        await eventually(() => versions.lastOrNull == version);

        // Another phone, or this one after it was closed: from the server.
        final fresh = ProfileRepository(db: db, outbox: outbox, api: api);
        expect(await fresh.media(PageMedia.logo), bytes);
        // Without the net there is nothing to show, and nothing breaks.
        fake.setOffline(true);
        expect(
          await ProfileRepository(
            db: db,
            outbox: outbox,
            api: api,
          ).media(PageMedia.logo),
          isNull,
        );
        expect(await fresh.media(PageMedia.logo), bytes);
        fake.setOffline(false);

        await repo.removeMedia(PageMedia.logo);
        expect(await repo.media(PageMedia.logo), isNull);
        expect(fake.media, isEmpty);
        await eventually(() => versions.last == null);
        await sub.cancel();
      },
    );
  });

  test('currentSlug reads GET /profile (online)', () async {
    expect(await repo.currentSlug(), isNull);
    await repo.setSlug('my-slug');
    expect(await repo.currentSlug(), 'my-slug');
  });
}
