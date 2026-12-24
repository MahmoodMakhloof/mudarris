import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/data/repos/groups_repository.dart';
import 'package:mudarris_teacher/data/sync/command_specs.dart';
import 'package:mudarris_teacher/data/sync/outbox.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../support/ffi_db_opener.dart';

const _contractKeys = {
  'id', 'name', 'subject', 'stage', 'gradeYear', 'schedule', 'maxStudents',
  'billingMode', 'pricePerMonth', 'pricePerSession', 'sessionsPerPayment', 'chargeAbsence', 'isOnline', 'color',
  'sortOrder',
};

const _g1 = '00000000-0000-4000-8000-000000000001';
const _g2 = '00000000-0000-4000-8000-000000000002';
const _g3 = '00000000-0000-4000-8000-000000000003';

Map<String, dynamic> feedGroup(String id, {String status = 'active'}) => {
  'id': id,
  'name': 'ثالثة ثانوي',
  'subject': 'math',
  'stage': 'secondary',
  'gradeYear': '3rd_secondary',
  'schedule': <Object>[],
  'maxStudents': 30,
  'billingMode': 'monthly',
  'pricePerMonth': '250.00',
  'pricePerSession': '0.00',
  'isOnline': false,
  'color': null,
  'sortOrder': 0,
  'status': status,
};

void main() {
  late Database db;
  late Outbox outbox;
  late GroupsRepository repo;

  setUp(() async {
    db = await FfiDbOpener().open('t1');
    outbox = Outbox(db);
    repo = GroupsRepository(db: db, outbox: outbox);
  });
  tearDown(() => db.close());

  Future<void> seed(Map<String, dynamic> data) async {
    final spec = feedTableFor('groups')!;
    await db.insert(spec.table, spec.toRow(data['id'] as String, data));
  }

  Future<Map<String, dynamic>> lastPayload() async =>
      (await outbox.pending()).last.payloadMap;

  const draft = GroupDraft(
    name: ' ثالثة ثانوي ',
    subject: 'math',
    stage: 'secondary',
    gradeYear: '3rd_secondary',
    pricePerMonth: Money(25000),
  );

  test('commands are registered with Arabic labels and edit_groups', () {
    for (final t in ['group.create', 'group.patch']) {
      expect(kCommandSpecs[t]!.labelAr, isNotEmpty);
      expect(kCommandSpecs[t]!.permission, 'edit_groups');
    }
    expect(kCommandSpecs['entity.delete']!.labelAr, isNotEmpty);
  });

  test('create enqueues contract keys only and a 2-decimal money string', () async {
    await repo.create(draft);
    final p = await lastPayload();
    expect(_contractKeys.containsAll(p.keys), isTrue, reason: '${p.keys}');
    expect(p['name'], 'ثالثة ثانوي');
    expect(p['pricePerMonth'], '250.00');
    expect(p.containsKey('pricePerSession'), isFalse);
    expect(RegExp(r'^[0-9a-f-]{36}$').hasMatch(p['id'] as String), isTrue);
    expect((await outbox.pending()).single.type, 'group.create');
  });

  test('a created group shows in watchAll at once, pending', () async {
    await repo.create(draft);
    final list = await repo.watchAll().first;
    expect(list.single.pending, isTrue);
    expect(list.single.group.name, 'ثالثة ثانوي');
    expect(list.single.group.pricePerMonth, const Money(25000));
    expect(list.single.group.status, GroupStatus.active);
  });

  test('re-projecting create is idempotent and never overwrites a server row', () async {
    await repo.create(draft);
    final e = (await outbox.pending()).single;
    final spec = kCommandSpecs['group.create']!;
    await db.transaction((tx) => spec.applyLocal(tx, e.payloadMap, e.commandId));
    expect((await db.query('groups')).length, 1);
    final id = e.payloadMap['id'] as String;
    await db.insert(
      'groups',
      feedTableFor('groups')!.toRow(id, {...feedGroup(id), 'name': 'الخادم'}),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await db.transaction((tx) => spec.applyLocal(tx, e.payloadMap, e.commandId));
    final row = (await repo.watchAll().first).single;
    expect(row.group.name, 'الخادم');
    expect(row.pending, isFalse);
  });

  test('a deleted group from the feed is hidden; archived stays', () async {
    await seed(feedGroup(_g1));
    await seed(feedGroup(_g2, status: 'deleted'));
    await seed(feedGroup(_g3, status: 'archived'));
    final list = await repo.watchAll().first;
    expect(list.map((g) => g.group.id), [_g1, _g3]);
  });

  test('a colour picked as Color(0xFF2F7D5B) is sent as "#2F7D5B"', () async {
    await repo.create(
      GroupDraft(
        name: 'أ',
        subject: 'math',
        stage: 'secondary',
        gradeYear: '3rd_secondary',
        color: colorToHex(const Color(0xFF2F7D5B)),
      ),
    );
    expect((await lastPayload())['color'], '#2F7D5B');
    expect(hexToColor('#2F7D5B'), const Color(0xFF2F7D5B));
    for (final c in kGroupPalette) {
      expect(RegExp(r'^#[0-9A-F]{6}$').hasMatch(c), isTrue, reason: c);
    }
  });

  test('create validates like the server before enqueueing', () async {
    GroupDraft d({
      String name = 'أ',
      String gradeYear = '3rd_secondary',
      int? max,
      int? sort,
      Money? price,
      String? color,
      List<ScheduleItem>? schedule,
    }) => GroupDraft(
      name: name,
      subject: 'math',
      stage: 'secondary',
      gradeYear: gradeYear,
      maxStudents: max,
      sortOrder: sort,
      pricePerMonth: price,
      color: color,
      schedule: schedule,
    );
    ScheduleItem s({String day = 'monday', String time = '10:00', int mins = 60}) =>
        ScheduleItem(day: day, time: time, durationMinutes: mins);
    for (final bad in [
      d(name: '  '),
      d(name: 'x' * 201),
      d(gradeYear: '3rd_primary'),
      d(gradeYear: 'nope'),
      d(max: 0),
      d(max: 10001),
      d(sort: -1),
      d(sort: 100001),
      d(price: const Money(-1)),
      d(color: '#2f7d5b'),
      d(color: '2F7D5B'),
      d(schedule: [for (var i = 0; i < 15; i++) s()]),
      d(schedule: [s(time: '24:00')]),
      d(schedule: [s(mins: 10)]),
      d(schedule: [s(mins: 481)]),
      d(schedule: [s(day: 'someday')]),
    ]) {
      expect(() => repo.create(bad), throwsArgumentError);
    }
    expect(await outbox.pending(), isEmpty);
    await repo.create(d(schedule: [for (var i = 0; i < 14; i++) s()]));
    expect(((await lastPayload())['schedule'] as List).length, 14);
  });

  test('patch enqueues {id, fields} and projects without marking a server row', () async {
    await seed(feedGroup(_g1));
    await repo.patch(_g1, {'name': 'جديد', 'pricePerMonth': const Money(30000)});
    expect(await lastPayload(), {
      'id': _g1,
      'fields': {'name': 'جديد', 'pricePerMonth': '300.00'},
    });
    var g = (await repo.watchAll().first).single;
    expect(g.group.name, 'جديد');
    expect(g.group.pricePerMonth, const Money(30000));
    expect(g.pending, isFalse);
    // A limit may be taken off; zero is not one.
    await repo.patch(_g1, {'maxStudents': null});
    expect((await repo.watchAll().first).single.group.maxStudents, isNull);
    expect(() => repo.patch(_g1, {'maxStudents': 0}), throwsArgumentError);
    expect(() => repo.patch(_g1, {}), throwsArgumentError);
    expect(() => repo.patch(_g1, {'status': 'archived'}), throwsArgumentError);
    expect(() => repo.patch(_g1, {'gradeYear': '3rd_primary'}), throwsArgumentError);
    expect(() => repo.patch(_g1, {'stage': 'primary'}), throwsArgumentError);
    await repo.patch(_g1, {'stage': 'primary', 'gradeYear': '1st_primary'});
    g = (await repo.watchAll().first).single;
    expect(g.group.stage, Stage.primary);
  });

  test('how a group pays by the class goes with it, and shows at once', () async {
    await repo.create(
      const GroupDraft(
        name: 'أ',
        subject: 'math',
        stage: 'secondary',
        gradeYear: '3rd_secondary',
        billingMode: 'per_session',
        pricePerSession: Money(5000),
        sessionsPerPayment: 8,
        chargeAbsence: true,
      ),
    );
    final p = await lastPayload();
    expect((p['sessionsPerPayment'], p['chargeAbsence']), (8, true));
    final id = p['id'] as String;
    var g = (await repo.watchAll().first).single.group;
    expect((g.sessionsPerPayment, g.chargeAbsence), (8, true));
    await repo.patch(id, {'sessionsPerPayment': 4, 'chargeAbsence': false});
    expect((await lastPayload())['fields'], {
      'sessionsPerPayment': 4,
      'chargeAbsence': false,
    });
    g = (await repo.watchAll().first).single.group;
    expect((g.sessionsPerPayment, g.chargeAbsence), (4, false));
    for (final bad in [0, 61, '4', null]) {
      expect(
        () => repo.patch(id, {'sessionsPerPayment': bad}),
        throwsArgumentError,
      );
    }
    expect(() => repo.patch(id, {'chargeAbsence': 1}), throwsArgumentError);
    // A row written before the two were known: a class at a time, and only the ones he comes to.
    await seed(feedGroup(_g1));
    g = (await repo.watchAll().first)
        .firstWhere((e) => e.group.id == _g1)
        .group;
    expect((g.sessionsPerPayment, g.chargeAbsence), (1, false));
  });

  test('patch of a pending create follows the latest command id', () async {
    await repo.create(draft);
    final id = (await outbox.pending()).single.payloadMap['id'] as String;
    await repo.patch(id, {'name': 'ب'});
    final last = (await outbox.pending()).last.commandId;
    final r = await db.query('groups');
    expect(r.single[kPendingCommandColumn], last);
    expect(r.single[kPendingColumn], 1);
  });

  test('delete enqueues entity.delete and hides the group', () async {
    await seed(feedGroup(_g1));
    await repo.delete(_g1);
    expect(await lastPayload(), {'entity': 'group', 'id': _g1});
    expect((await outbox.pending()).last.type, 'entity.delete');
    expect(await repo.watchAll().first, isEmpty);
    expect((await db.query('groups')).single['status'], 'deleted');
  });
}
