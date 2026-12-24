import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/features/whatsapp/template_vars.dart';
import 'package:mudarris_teacher/features/whatsapp/templates_repository.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../support/eventually.dart';
import '../../support/ffi_db_opener.dart';

void main() {
  late Database db;
  late TemplatesRepository repo;
  var n = 0;

  setUp(() async {
    db = await FfiDbOpener().open('wa');
    n = 0;
    repo = TemplatesRepository(db: db, newId: () => 'custom-${++n}');
  });
  tearDown(() => db.close());

  /// The built-in texts.
  const builtin = 7;

  test('seeds the defaults, once', () async {
    final first = await repo.list();
    expect(
      [for (final t in first) t.kind],
      [
        TemplateKind.paymentReminder,
        TemplateKind.absence,
        TemplateKind.homework,
        TemplateKind.examResult,
        TemplateKind.followUp,
        TemplateKind.monthReport,
        TemplateKind.registration,
      ],
    );
    // A second repository over the same database does not seed again.
    final again = await TemplatesRepository(db: db).list();
    expect(again.length, builtin);
    expect(await db.query(LocalTables.whatsappTemplates), hasLength(builtin));
  });

  test('a phone from before the newer texts gets those alone', () async {
    await repo.list();
    // As it was with three texts, one of them edited.
    for (final k in [
      'follow_up',
      'month_report',
      'homework',
      'registration',
    ]) {
      await db.delete(
        LocalTables.whatsappTemplates,
        where: 'id = ?',
        whereArgs: ['default-$k'],
      );
    }
    await db.update(
      LocalTables.localPrefs,
      {'value': '1'},
      where: 'key = ?',
      whereArgs: ['whatsapp_templates_seeded'],
    );
    final old = TemplatesRepository(db: db);
    final absence = (await repo.list()).firstWhere(
      (t) => t.kind == TemplateKind.absence,
    );
    await repo.save(absence.copyWith(body: 'نصي أنا'));
    final now = await old.list();
    expect(now, hasLength(builtin));
    expect(
      now.firstWhere((t) => t.kind == TemplateKind.absence).body,
      'نصي أنا',
    );
  });

  test('a failed seeding is not cached: the next call seeds', () async {
    await db.execute(
      'ALTER TABLE ${LocalTables.whatsappTemplates} RENAME TO wa_tmp',
    );
    await expectLater(repo.list(), throwsA(anything));
    await db.execute(
      'ALTER TABLE wa_tmp RENAME TO ${LocalTables.whatsappTemplates}',
    );
    expect((await repo.list()).length, builtin);
    expect(await db.query(LocalTables.whatsappTemplates), hasLength(builtin));
  });

  test(
    'a deleted custom template is gone; defaults cannot be deleted',
    () async {
      final t = await repo.create(title: 'تهنئة', body: 'مبروك {اسم_الطالب}');
      expect((await repo.list()).length, builtin + 1);
      await repo.delete(t.id);
      expect((await repo.list()).length, builtin);
      await repo.delete((await repo.list()).first.id);
      expect((await repo.list()).length, builtin);
    },
  );

  test(
    'defaults carry no legacy wording and use only known variables',
    () async {
      for (final t in await repo.list()) {
        expect(t.body, isNot(contains('المستر')));
        expect(t.body, isNot(contains('بدوي')));
        final vars = RegExp(r'\{([^{}]+)\}').allMatches(t.body);
        for (final m in vars) {
          expect(kTemplateVariables, contains('{${m.group(1)}}'));
        }
      }
    },
  );

  test('editing keeps the id; reset restores the built-in text', () async {
    final d = (await repo.list()).first;
    await repo.save(d.copyWith(body: 'نص جديد'));
    expect((await repo.list()).first.body, 'نص جديد');
    await repo.reset(d.id);
    expect((await repo.list()).first.body, d.body);
  });

  test('blank body and blank custom title are refused', () async {
    expect(
      () => repo.create(title: 'x', body: '   '),
      throwsA(isA<TemplateInputError>()),
    );
    expect(
      () => repo.create(title: ' ', body: 'نص'),
      throwsA(isA<TemplateInputError>()),
    );
    final d = (await repo.list()).first;
    expect(
      () => repo.save(d.copyWith(body: '')),
      throwsA(isA<TemplateInputError>()),
    );
  });

  test('watch re-emits after a change', () async {
    final seen = <int>[];
    final sub = repo.watch().listen((l) => seen.add(l.length));
    await eventually(() => seen.isNotEmpty);
    await repo.create(title: 'ج', body: 'نص');
    await eventually(() => seen.last > builtin);
    await sub.cancel();
    expect(seen.first, builtin);
    expect(seen.last, builtin + 1);
  });

  group('who was written to', () {
    test('a round remembers its students and the text typed for it', () async {
      expect((await repo.sentIn('absent:2026-12-04')).ids, isEmpty);
      await repo.markSent('absent:2026-12-04', 's1');
      await repo.markSent('absent:2026-12-04', 's2');
      await repo.markSent('absent:2026-12-04', 's1');
      await repo.markSent('group:g1:2026-12-04', 's1', text: 'حصة بكرة');
      final absent = await repo.sentIn('absent:2026-12-04');
      expect(absent.ids, {'s1', 's2'});
      expect(absent.text, isNull);
      final group = await repo.sentIn('group:g1:2026-12-04');
      expect(group.ids, {'s1'});
      expect(group.text, 'حصة بكرة');
      // Still there after the app was closed.
      final again = TemplatesRepository(db: db);
      expect((await again.sentIn('absent:2026-12-04')).ids, {'s1', 's2'});
    });

    test('a round can start over without touching the others', () async {
      await repo.markSent('group:g1:2026-12-04', 's1', text: 'حصة بكرة');
      await repo.markSent('codes', 's1');
      await repo.forgetRound('group:g1:2026-12-04');
      final group = await repo.sentIn('group:g1:2026-12-04');
      expect(group.ids, isEmpty);
      expect(group.text, isNull);
      expect((await repo.sentIn('codes')).ids, {'s1'});
    });

    test('many at once, and some of them taken back', () async {
      await repo.markAllSent('cards', ['s1', 's2', 's3']);
      await repo.markAllSent('cards', ['s2'], sent: false);
      expect((await repo.sentIn('cards')).ids, {'s1', 's3'});
      await repo.markAllSent('cards', ['s1', 's4']);
      expect((await repo.sentIn('cards')).ids, {'s1', 's3', 's4'});
    });

    test('old rounds are dropped, the codes and the cards never', () async {
      Future<void> old(String round) => db.insert(LocalTables.localPrefs, {
        'key': 'whatsapp_sent:$round',
        'value': '{"at":"2020-01-01T00:00:00.000Z","ids":["s1"]}',
      });
      await old('absent:2020-01-01');
      await old('codes');
      await old('cards');
      await repo.markSent('absent:2026-12-04', 's1');
      expect((await repo.sentIn('absent:2020-01-01')).ids, isEmpty);
      expect((await repo.sentIn('codes')).ids, {'s1'});
      expect((await repo.sentIn('cards')).ids, {'s1'});
    });
  });
}
