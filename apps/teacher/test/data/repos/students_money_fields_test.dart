import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/data/repos/students_repository.dart';
import 'package:mudarris_teacher/data/sync/outbox.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../support/ffi_db_opener.dart';
import 'students_repository_test.dart' show feedStudent;

const _s1 = '00000000-0000-4000-8000-0000000000a1';

void main() {
  late Database db;
  late Outbox outbox;
  late StudentsRepository repo;

  setUp(() async {
    db = await FfiDbOpener().open('t1');
    outbox = Outbox(db);
    repo = StudentsRepository(db: db, outbox: outbox);
    final spec = feedTableFor('students')!;
    final d = feedStudent(_s1);
    await db.insert(spec.table, spec.toRow(_s1, d));
  });
  tearDown(() => db.close());

  Future<Map<String, dynamic>> lastFields() async =>
      ((await outbox.pending()).last.payloadMap['fields'] as Map)
          .cast<String, dynamic>();

  Future<void> expectRefused(
    Map<String, dynamic> fields, {
    Set<String>? keys,
  }) async {
    final before = await outbox.count();
    await expectLater(
      repo.patch(_s1, fields, exemptionKeys: keys),
      throwsA(isA<ArgumentError>()),
      reason: '$fields',
    );
    expect(await outbox.count(), before);
  }

  group('student.patch money fields', () {
    test('discountType none, sibling, free (with reason), custom', () async {
      await repo.patch(_s1, {'discountType': 'sibling'});
      expect(await lastFields(), {'discountType': 'sibling'});
      await repo.patch(
        _s1,
        {'discountType': 'free', 'exemptionReason': 'orphan'},
        exemptionKeys: {'orphan', 'poor'},
      );
      expect(await lastFields(), {
        'discountType': 'free',
        'exemptionReason': 'orphan',
      });
      await repo.patch(_s1, {
        'discountType': 'custom',
        'discountValue': const Money(1050),
        'discountIsPercent': false,
      });
      expect(await lastFields(), {
        'discountType': 'custom',
        'discountValue': '10.50',
        'discountIsPercent': false,
      });
      await repo.patch(_s1, {'discountType': 'none', 'exemptionReason': null});
      expect((await lastFields())['exemptionReason'], isNull);
    });

    test('an unknown discount type is refused', () async {
      await expectRefused({'discountType': 'vip'});
    });

    test('free needs a known exemption reason (the profile list)', () async {
      await expectRefused({'discountType': 'free'});
      await expectRefused({'discountType': 'free', 'exemptionReason': '  '});
      await expectRefused(
        {'discountType': 'free', 'exemptionReason': 'made_up'},
        keys: {'orphan'},
      );
    });

    test(
      'a student already free keeps being valid when only a note changes',
      () async {
        final spec = feedTableFor('students')!;
        await db.update(
          spec.table,
          spec.toRow(_s1, {
            ...feedStudent(_s1),
            'discountType': 'free',
            'exemptionReason': 'orphan',
          }),
          where: 'id = ?',
          whereArgs: [_s1],
        );
        await repo.patch(_s1, {'notes': 'ملاحظة'}, exemptionKeys: {'orphan'});
        // Switching away from the reason while still free is refused.
        await expectRefused({'exemptionReason': null});
      },
    );

    test(
      'a percent discount is at most 100, a fixed one is not capped by it',
      () async {
        await repo.patch(_s1, {
          'discountType': 'custom',
          'discountValue': const Money(10000),
          'discountIsPercent': true,
        });
        await expectRefused({
          'discountType': 'custom',
          'discountValue': const Money(10001),
          'discountIsPercent': true,
        });
        // Only the value changes while the stored row is a percent.
        await expectRefused({'discountValue': const Money(15000)});
        await repo.patch(_s1, {
          'discountValue': const Money(15000),
          'discountIsPercent': false,
        });
        expect((await lastFields())['discountValue'], '150.00');
      },
    );

    test('negative values and a negative custom fee are refused', () async {
      await expectRefused({'discountValue': const Money(-1)});
      await expectRefused({'customMonthlyFee': const Money(-100)});
    });

    test('private student: isPrivate, custom fee, schedule', () async {
      await repo.patch(_s1, {
        'isPrivate': true,
        'customMonthlyFee': const Money(40000),
        'privateSchedule': [
          const ScheduleItem(
            day: 'saturday',
            time: '17:00',
            durationMinutes: 60,
            location: ' البيت ',
          ),
        ],
      });
      expect(await lastFields(), {
        'isPrivate': true,
        'customMonthlyFee': '400.00',
        'privateSchedule': [
          {
            'day': 'saturday',
            'time': '17:00',
            'durationMinutes': 60,
            'location': 'البيت',
          },
        ],
      });
      await repo.patch(_s1, {
        'privateSchedule': null,
        'customMonthlyFee': null,
      });
      expect(await lastFields(), {
        'privateSchedule': null,
        'customMonthlyFee': null,
      });
    });

    test('a bad schedule item is refused', () async {
      await expectRefused({
        'privateSchedule': [
          const ScheduleItem(day: 'funday', time: '17:00', durationMinutes: 60),
        ],
      });
      await expectRefused({
        'privateSchedule': [
          const ScheduleItem(day: 'monday', time: '25:00', durationMinutes: 60),
        ],
      });
      await expectRefused({
        'privateSchedule': [
          const ScheduleItem(day: 'monday', time: '17:00', durationMinutes: 10),
        ],
      });
      await expectRefused({
        'privateSchedule': [
          for (var i = 0; i < 15; i++)
            const ScheduleItem(
              day: 'monday',
              time: '17:00',
              durationMinutes: 60,
            ),
        ],
      });
    });

    test('the local row follows the patch (pending)', () async {
      await repo.patch(_s1, {
        'discountType': 'custom',
        'discountValue': const Money(2500),
        'discountIsPercent': true,
      });
      final row = (await repo.watchOne(_s1).first)!.student;
      expect(row.discountType, DiscountType.custom);
      expect(row.discountValue, const Money(2500));
    });
  });

  group('student.create money fields', () {
    test(
      'discount, exemption and private schedule go in the payload',
      () async {
        await repo.create(
          const StudentDraft(
            name: 'سلمى',
            discountType: 'custom',
            discountValue: Money(500),
            discountIsPercent: false,
            isPrivate: true,
            customMonthlyFee: Money(30000),
            privateSchedule: [
              ScheduleItem(day: 'sunday', time: '09:30', durationMinutes: 45),
            ],
          ),
        );
        final p = (await outbox.pending()).last.payloadMap;
        expect(p['discountType'], 'custom');
        expect(p['discountValue'], '5.00');
        expect(p['discountIsPercent'], false);
        expect(p['isPrivate'], true);
        expect(p['customMonthlyFee'], '300.00');
        expect(p['privateSchedule'], [
          {'day': 'sunday', 'time': '09:30', 'durationMinutes': 45},
        ]);
      },
    );

    test('free without a reason and a percent over 100 are refused', () async {
      await expectLater(
        repo.create(const StudentDraft(name: 'س', discountType: 'free')),
        throwsA(isA<ArgumentError>()),
      );
      await expectLater(
        repo.create(
          const StudentDraft(
            name: 'س',
            discountType: 'custom',
            discountValue: Money(10100),
          ),
        ),
        throwsA(isA<ArgumentError>()),
      );
      expect(await outbox.count(), 0);
    });
  });
}
