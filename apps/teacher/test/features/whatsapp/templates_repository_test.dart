import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/features/whatsapp/template_vars.dart';
import 'package:mudarris_teacher/features/whatsapp/templates_repository.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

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

  test('seeds the three defaults, once', () async {
    final first = await repo.list();
    expect(
      [for (final t in first) t.kind],
      [
        TemplateKind.paymentReminder,
        TemplateKind.absence,
        TemplateKind.examResult,
      ],
    );
    // A second repository over the same database does not seed again.
    final again = await TemplatesRepository(db: db).list();
    expect(again.length, 3);
    expect(await db.query(LocalTables.whatsappTemplates), hasLength(3));
  });

  test('a failed seeding is not cached: the next call seeds', () async {
    await db.execute(
      'ALTER TABLE ${LocalTables.whatsappTemplates} RENAME TO wa_tmp',
    );
    await expectLater(repo.list(), throwsA(anything));
    await db.execute(
      'ALTER TABLE wa_tmp RENAME TO ${LocalTables.whatsappTemplates}',
    );
    expect((await repo.list()).length, 3);
    expect(await db.query(LocalTables.whatsappTemplates), hasLength(3));
  });

  test(
    'a deleted custom template is gone; defaults cannot be deleted',
    () async {
      final t = await repo.create(title: 'تهنئة', body: 'مبروك {اسم_الطالب}');
      expect((await repo.list()).length, 4);
      await repo.delete(t.id);
      expect((await repo.list()).length, 3);
      await repo.delete((await repo.list()).first.id);
      expect((await repo.list()).length, 3);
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
    await pumpEventQueue();
    await repo.create(title: 'ج', body: 'نص');
    await pumpEventQueue();
    await sub.cancel();
    expect(seen.first, 3);
    expect(seen.last, 4);
  });
}
