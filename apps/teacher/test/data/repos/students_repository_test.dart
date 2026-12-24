import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/core/teacher_copy.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/data/repos/access_codes_repository.dart';
import 'package:mudarris_teacher/data/repos/groups_specs.dart';
import 'package:mudarris_teacher/data/repos/students_repository.dart';
import 'package:mudarris_teacher/data/sync/command_specs.dart';
import 'package:mudarris_teacher/data/sync/outbox.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../support/eventually.dart';
import '../../support/fake_profile.dart';
import '../../support/ffi_db_opener.dart';

const _s1 = '00000000-0000-4000-8000-0000000000a1';
const _s2 = '00000000-0000-4000-8000-0000000000a2';
const _g1 = '00000000-0000-4000-8000-000000000001';

Map<String, dynamic> feedStudent(
  String id, {
  String name = 'أحمد علي',
  String? phone,
  String? parentPhone,
  String cardCode = 'ABCD2345',
  String? groupId,
  String? familyId,
  String status = 'active',
  String? deletedAt,
}) => {
  'id': id,
  'name': name,
  'cardCode': cardCode,
  'phone': phone,
  'parentName': null,
  'parentPhone': parentPhone,
  'groupId': groupId,
  'discountType': 'none',
  'discountValue': '0.00',
  'discountIsPercent': true,
  'exemptionReason': null,
  'familyId': familyId,
  'isPrivate': false,
  'customMonthlyFee': null,
  'privateSchedule': null,
  'status': status,
  'notes': null,
  'joinDate': '2026-12-01',
  'deletedAt': deletedAt,
  'updatedAt': '2026-12-01T00:00:00.000Z',
};

void main() {
  late Database db;
  late Outbox outbox;
  late StudentsRepository repo;

  setUp(() async {
    db = await FfiDbOpener().open('t1');
    outbox = Outbox(db);
    repo = StudentsRepository(db: db, outbox: outbox);
  });
  tearDown(() => db.close());

  Future<void> seed(Map<String, dynamic> data, {bool replace = false}) async {
    final spec = feedTableFor('students')!;
    await db.insert(
      spec.table,
      spec.toRow(data['id'] as String, data),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<Map<String, dynamic>> lastPayload() async =>
      (await outbox.pending()).last.payloadMap;

  test('commands are registered with labels; entity.delete once', () {
    for (final t in ['student.create', 'student.patch']) {
      expect(kCommandSpecs[t]!.labelAr, isNotEmpty);
      expect(kCommandSpecs[t]!.permission, 'edit_students');
    }
    expect(kCommandSpecs['entity.delete'], isNotNull);
  });

  test(
    'create canonicalises phones, null for none, 8-char card code',
    () async {
      final id = await repo.create(
        const StudentDraft(
          name: ' أحمد ',
          phone: '٠١٠١٢٣٤٥٦٧٨',
          parentPhone: '  ',
        ),
      );
      final p = await lastPayload();
      expect(p['id'], id);
      expect(p['phone'], '01012345678');
      expect(p['parentPhone'], isNull);
      expect(p.containsKey('parentPhone'), isTrue);
      expect(p['name'], 'أحمد');
      expect(
        RegExp(r'^[0-9A-HJKMNP-TV-Z]{8}$').hasMatch(p['cardCode'] as String),
        isTrue,
      );
      expect((await outbox.pending()).single.type, 'student.create');
    },
  );

  test('create refuses what the strict schema refuses', () async {
    for (final bad in [
      const StudentDraft(name: '  '),
      StudentDraft(name: 'x' * 201),
      const StudentDraft(name: 'أ', phone: '123'),
      const StudentDraft(name: 'أ', parentPhone: '0501234567'),
      StudentDraft(name: 'أ', notes: 'n' * 2001),
      StudentDraft(name: 'أ', parentName: 'n' * 201),
      const StudentDraft(name: 'أ', groupId: 'not-a-uuid'),
    ]) {
      expect(() => repo.create(bad), throwsArgumentError);
    }
    expect(await outbox.pending(), isEmpty);
  });

  test(
    'a created student shows at once, pending; re-projection idempotent',
    () async {
      await repo.create(const StudentDraft(name: 'سارة'));
      var list = await repo.watch().first;
      expect(list.single.pending, isTrue);
      expect(list.single.student.name, 'سارة');
      expect(list.single.student.status, StudentStatus.active);
      final e = (await outbox.pending()).single;
      final spec = kCommandSpecs['student.create']!;
      await db.transaction(
        (tx) => spec.applyLocal(tx, e.payloadMap, e.commandId),
      );
      expect((await db.query('students')).length, 1);
      // A server row wins and is never marked pending again.
      final id = e.payloadMap['id'] as String;
      await seed(feedStudent(id, name: 'الخادم'));
      await db.transaction(
        (tx) => spec.applyLocal(tx, e.payloadMap, e.commandId),
      );
      list = await repo.watch().first;
      expect(list.single.student.name, 'الخادم');
      expect(list.single.pending, isFalse);
    },
  );

  test(
    'the feed row carries a replaced card code and the UI shows it',
    () async {
      await repo.create(const StudentDraft(name: 'سارة'));
      final id = (await lastPayload())['id'] as String;
      await seed(feedStudent(id, name: 'سارة', cardCode: 'ZZZZ9999'));
      final list = await repo.watch().first;
      expect(list.single.student.cardCode, 'ZZZZ9999');
    },
  );

  test('search: Arabic normalised name, phone, card code', () async {
    await seed(feedStudent(_s1, name: 'أحمد علي', phone: '01012345678'));
    await seed(
      feedStudent(
        _s2,
        name: 'منى',
        cardCode: 'QWER7890',
        parentPhone: '01234567890',
      ),
    );
    Future<List<String>> ids(String q) async => [
      for (final e in await repo.watch(query: q).first) e.student.id,
    ];
    expect(await ids('احمد'), [_s1]);
    expect(await ids('إحمد'), [_s1]);
    expect(await ids('مني'), [_s2]);
    expect(await ids('٠١٠١٢٣'), [_s1]);
    expect(await ids('0123456789'), [_s2]);
    expect(await ids('qwer'), [_s2]);
    expect(await ids(''), hasLength(2));
    expect(normalizeArabic('مَدرِّسة'), 'مدرسه');
  });

  test('filter by group and status; deleted hidden', () async {
    await seed(feedStudent(_s1, groupId: _g1));
    await seed(feedStudent(_s2, status: 'inactive'));
    await seed(
      feedStudent(
        '00000000-0000-4000-8000-0000000000a3',
        deletedAt: '2026-12-02T00:00:00Z',
      ),
    );
    expect(
      [for (final e in await repo.watch(groupId: _g1).first) e.student.id],
      [_s1],
    );
    expect(
      [
        for (final e in await repo.watch(status: StudentStatus.inactive).first)
          e.student.id,
      ],
      [_s2],
    );
    expect(await repo.watch().first, hasLength(2));
  });

  test('watchCounts: the active students of each group, kept current', () async {
    await seed(feedStudent(_s1, groupId: _g1));
    await seed(feedStudent(_s2, groupId: _g1, status: 'inactive'));
    final seen = <Map<String, int>>[];
    final sub = repo.watchCounts().listen(seen.add);
    addTearDown(sub.cancel);
    await eventually(() => seen.isNotEmpty);
    expect(seen.last, {_g1: 1});
    await repo.patch(_s2, {'status': 'active'});
    await eventually(() => seen.last[_g1] == 2);
    await repo.delete(_s1);
    await eventually(() => seen.last[_g1] == 1);
  });

  test('patch enqueues {id, fields}; validates; projects', () async {
    await seed(feedStudent(_s1));
    await repo.patch(_s1, {
      'name': 'جديد',
      'phone': '+201012345678',
      'parentPhone': null,
    });
    expect(await lastPayload(), {
      'id': _s1,
      'fields': {'name': 'جديد', 'phone': '01012345678', 'parentPhone': null},
    });
    final e = (await repo.watch().first).single;
    expect(e.student.name, 'جديد');
    expect(e.pending, isFalse);
    expect(() => repo.patch(_s1, {}), throwsArgumentError);
    expect(
      () => repo.patch(_s1, {'cardCode': 'ABCD2345'}),
      throwsArgumentError,
    );
    expect(() => repo.patch(_s1, {'phone': '12'}), throwsArgumentError);
    expect(() => repo.patch(_s1, {'status': 'gone'}), throwsArgumentError);
  });

  test('delete enqueues entity.delete student and hides the row', () async {
    await seed(feedStudent(_s1));
    await repo.delete(_s1);
    expect(await lastPayload(), {'entity': 'student', 'id': _s1});
    expect(await repo.watch().first, isEmpty);
    // idempotent re-projection
    final e = (await outbox.pending()).single;
    await db.transaction(
      (tx) => kCommandSpecs['entity.delete']!.applyLocal(
        tx,
        e.payloadMap,
        e.commandId,
      ),
    );
    expect(await repo.watch().first, isEmpty);
  });

  test(
    'entity.delete: unknown entity is a no-op, handlers keyed by entity',
    () async {
      await seed(feedStudent(_s1));
      expect(entityDeleteHandlers.keys, containsAll(['group', 'student']));
      await db.transaction(
        (tx) => kCommandSpecs['entity.delete']!.applyLocal(tx, {
          'entity': 'hologram',
          'id': _s1,
        }, 'c1'),
      );
      expect(await repo.watch().first, hasLength(1));
    },
  );

  test('siblings and linkSibling', () async {
    await seed(feedStudent(_s1, familyId: 'f1'));
    await seed(feedStudent(_s2, name: 'منى'));
    await seed(
      feedStudent(
        '00000000-0000-4000-8000-0000000000a3',
        name: 'ثالث',
        familyId: 'f1',
      ),
    );
    expect(
      [for (final s in await repo.siblings('f1')) s.id],
      [_s1, '00000000-0000-4000-8000-0000000000a3'],
    );
    // a already has a family: reused.
    final fam = '00000000-0000-4000-8000-0000000000f1';
    await seed(feedStudent(_s1, familyId: fam));
    await repo.linkSibling(_s1, _s2);
    final pend = await outbox.pending();
    final b = pend.last.payloadMap;
    expect(b['id'], _s2);
    expect((b['fields'] as Map)['familyId'], fam);
    expect((await repo.siblings(fam)).map((s) => s.id).toSet(), {_s1, _s2});
  });

  test('linking merges both families: A+B and C+D end in one family', () async {
    const a = '00000000-0000-4000-8000-0000000000b1';
    const b = '00000000-0000-4000-8000-0000000000b2';
    const c = '00000000-0000-4000-8000-0000000000b3';
    const d = '00000000-0000-4000-8000-0000000000b4';
    const f1 = '00000000-0000-4000-8000-0000000000f1';
    const f2 = '00000000-0000-4000-8000-0000000000f2';
    await seed(feedStudent(a, name: 'ا', familyId: f1));
    await seed(feedStudent(b, name: 'ب', familyId: f1));
    await seed(feedStudent(c, name: 'ج', familyId: f2));
    await seed(feedStudent(d, name: 'د', familyId: f2));
    await repo.linkSibling(a, c);
    final fams = {
      for (final e in await repo.watch().first)
        e.student.id: e.student.familyId,
    };
    expect(fams.values.toSet(), hasLength(1));
    expect(fams.keys.toSet(), {a, b, c, d});
    expect(fams[a], isNotNull);
    // Only the students that changed were patched.
    expect((await outbox.pending()).length, 2);
  });

  test('linkSibling without a family makes a new uuid for both', () async {
    await seed(feedStudent(_s1));
    await seed(feedStudent(_s2, name: 'منى'));
    await repo.linkSibling(_s1, _s2);
    final fams = {
      for (final e in await outbox.pending())
        (e.payloadMap['fields'] as Map)['familyId'],
    };
    expect(fams, hasLength(1));
    expect(RegExp(r'^[0-9a-f-]{36}$').hasMatch(fams.single as String), isTrue);
    expect(await outbox.pending(), hasLength(2));
  });

  group('access codes', () {
    final student = StudentRow.fromJson(
      feedStudent(_s1, name: 'أحمد', parentPhone: '01012345678'),
    );
    final copy = TeacherCopy(TeacherProfileRow.fromJson(profileJson()));
    final codes = AccessCodes.fromJson(const {
      'parent': 'ABCD-EFGH-JKMN',
      'student': 'PQRS-TVWX-0123',
    });

    test('wa.me url, parent code', () {
      final u = whatsAppShareUri(student, codes, copy);
      expect(u.toString(), startsWith('https://wa.me/201012345678?text='));
      final text = Uri.splitQueryString(u.query)['text']!;
      expect(
        text,
        'كود متابعة أحمد مع ${copy.titleWithName}: ABCD-EFGH-JKMN\n'
        'افتح اللينك ده، وهتلاقي التطبيق وخطواته:\n'
        'https://mudarris.online/parent#ABCD-EFGH-JKMN',
      );
    });

    test('asking for the consent leads to the same page', () {
      final u = whatsAppShareUri(student, codes, copy, forConsent: true);
      final text = Uri.splitQueryString(u.query)['text']!;
      expect(
        text,
        startsWith('محتاجين موافقة ولي الأمر على تسجيل بيانات أحمد'),
      );
      expect(text, endsWith('https://mudarris.online/parent#ABCD-EFGH-JKMN'));
    });

    test('student code wording; no parent phone', () {
      final noPhone = StudentRow.fromJson(feedStudent(_s1, name: 'أحمد'));
      final u = whatsAppShareUri(
        noPhone,
        codes,
        copy,
        scope: AccessScope.student,
      );
      expect(u.toString(), startsWith('https://wa.me/?text='));
      expect(
        Uri.splitQueryString(u.query)['text']!,
        allOf(
          startsWith(
            'كود الطالب أحمد مع ${copy.titleWithName}: PQRS-TVWX-0123',
          ),
          endsWith('/parent#PQRS-TVWX-0123'),
        ),
      );
    });

    test('shareCodesViaWhatsApp launches that url', () async {
      Uri? got;
      final ok = await shareCodesViaWhatsApp(
        student,
        codes,
        copy,
        launch: (u) async {
          got = u;
          return true;
        },
      );
      expect(ok, isTrue);
      expect(got.toString(), startsWith('https://wa.me/201012345678?text='));
    });

    test(
      'repository decodes codes, rotates, lists snake_case devices, revokes',
      () async {
        final calls = <String>[];
        final fixture = File('test/fixtures/devices.json').readAsStringSync();
        final client = MockClient((req) async {
          calls.add('${req.method} ${req.url.path}');
          final headers = {'content-type': 'application/json'};
          if (req.url.path.endsWith('/access-codes')) {
            return http.Response(
              jsonEncode({
                'parent': 'AAAA-BBBB-CCCC',
                'student': 'DDDD-EEEE-FFFF',
              }),
              200,
              headers: headers,
            );
          }
          if (req.url.path.endsWith('/rotate')) {
            return http.Response(
              jsonEncode({'code': 'ZZZZ-YYYY-XXXX'}),
              201,
              headers: headers,
            );
          }
          if (req.method == 'DELETE') return http.Response('', 204);
          return http.Response(fixture, 200, headers: headers);
        });
        final api = ApiClient(
          baseUrl: Uri.parse('https://x.test'),
          http: client,
          tokens: _Tokens(),
        );
        final repo = AccessCodesRepository(
          AccessCodesApi(api),
          ConsentApi(api),
        );
        final c = await repo.codes(_s1);
        expect(c.parent, 'AAAA-BBBB-CCCC');
        expect(c.student, 'DDDD-EEEE-FFFF');
        expect(await repo.rotate(_s1, AccessScope.parent), 'ZZZZ-YYYY-XXXX');
        final d = await repo.devices(_s1);
        expect(d.first.deviceName, 'Tab');
        expect(d.first.lastSeenAt, isNotNull);
        expect(d.last.scope, AccessScope.student);
        expect(d.last.isRevoked, isTrue);
        await repo.revoke(_s1, d.first.id);
        expect(calls.last, 'DELETE /students/$_s1/devices/${d.first.id}');
      },
    );
  });
}

class _Tokens implements TokenProvider {
  @override
  Future<String?> accessToken() async => 'tok';
  @override
  Future<String?> refreshAfter401() async => null;
}
