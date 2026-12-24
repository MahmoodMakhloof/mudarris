import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_family/features/classes/class_cards.dart';
import 'package:mudarris_family/features/classes/class_words.dart';

import '../home/home_fixtures.dart';

/// Saturday at four in the centre, Tuesday at half past six. 2026-12-10 is a Thursday.
final _student = parentHome().student;

void main() {
  const today = '2026-12-10';

  HeldClass? next(
    DateTime now, [
    List<Map<String, Object?>> changes = const [],
  ]) => nextClassOf(
    _student,
    [
      for (final c in changes) ClassChange.fromJson({...c}),
    ],
    today: today,
    now: now,
  );

  test('the next class by the hour, also from an answer kept for days', () {
    expect(next(DateTime(2026, 12, 10, 12))!.date, '2026-12-12');
    // Two days later on the same answer: it is on, then over.
    expect(next(DateTime(2026, 12, 12, 17))!.date, '2026-12-12');
    expect(next(DateTime(2026, 12, 12, 17, 30))!.date, '2026-12-15');
  });

  test('a clock that is far off is not believed', () {
    expect(dayToCountFrom(today, DateTime(2026, 12, 9)), today);
    expect(dayToCountFrom(today, DateTime(2026, 12, 24)), '2026-12-24');
    expect(dayToCountFrom(today, DateTime(2026, 12, 25)), today);
    expect(next(DateTime(2030, 1, 1, 23))!.date, '2026-12-12');
    expect(next(DateTime(2020))!.date, '2026-12-12');
  });

  test('changes are followed', () {
    final now = DateTime(2026, 12, 10, 12);
    expect(
      next(now, [changeJson('2026-12-12', 'cancelled')])!.date,
      '2026-12-15',
    );
    final moved = next(now, [
      changeJson(
        '2026-12-12',
        'moved',
        newDate: '2026-12-13',
        newTime: '18:00',
      ),
    ])!;
    expect(
      (moved.date, moved.time, moved.durationMinutes),
      ('2026-12-13', '18:00', 90),
    );
  });

  test('a student who learns alone has their own timetable', () {
    final alone = FamilyStudent.fromJson({
      'id': 's',
      'name': 'عمر',
      'status': 'active',
      'joinDate': null,
      'group': null,
      'privateSchedule': [
        {'day': 'friday', 'time': '10:00', 'durationMinutes': 60},
      ],
    });
    expect(
      nextClassOf(
        alone,
        const [],
        today: today,
        now: DateTime(2026, 12, 10),
      )!.date,
      '2026-12-11',
    );
  });

  test('the words', () {
    expect(nearDay('2026-12-10', today), 'النهارده');
    expect(nearDay('2026-12-11', today), 'بكرة');
    expect(nearDay('2026-12-12', today), 'السبت 12 ديسمبر');
    String say(Map<String, Object?> j) =>
        changeSentence(ClassChange.fromJson({...j}));
    expect(
      say(changeJson('2026-12-12', 'cancelled')),
      'حصة السبت 12 ديسمبر اتلغت',
    );
    expect(
      say(
        changeJson(
          '2026-12-12',
          'moved',
          newDate: '2026-12-13',
          newTime: '18:00',
        ),
      ),
      'حصة السبت 12 ديسمبر بقت الأحد 13 ديسمبر، 6:00 م',
    );
    expect(
      say(
        changeJson(
          '2026-12-12',
          'moved',
          newDate: '2026-12-12',
          newTime: '18:00',
        ),
      ),
      'حصة السبت 12 ديسمبر بقت الساعة 6:00 م',
    );
    expect(
      say(changeJson('2026-12-11', 'extra', newTime: '14:00')),
      'حصة زيادة الجمعة 11 ديسمبر، 2:00 م',
    );
  });

  test('what the home says: the near changes, and not the next one twice', () {
    HomeClasses of(List<Map<String, Object?>> changes) => HomeClasses.of(
      student: _student,
      changes: [
        for (final c in changes) ClassChange.fromJson({...c}),
      ],
      last: null,
      today: today,
      now: DateTime(2026, 12, 10, 12),
    );
    final h = of([
      changeJson('2027-01-02', 'cancelled'),
      changeJson('2026-12-15', 'cancelled'),
      changeJson('2026-12-11', 'extra', newTime: '14:00'),
      changeJson('2026-12-05', 'cancelled'),
    ]);
    // The extra one is the next class and says so itself; one is past and one is far.
    expect(h.next!.date, '2026-12-11');
    expect([for (final c in h.changes) c.date], ['2026-12-15']);
    expect(h.isEmpty, isFalse);
  });

  test('no timetable and nothing written: nothing to say', () {
    final s = FamilyStudent.fromJson({
      'id': 's',
      'name': 'عمر',
      'status': 'active',
      'joinDate': null,
      'group': null,
      'privateSchedule': null,
    });
    HomeClasses of(ClassNote? last) =>
        HomeClasses.of(student: s, changes: const [], last: last, today: today);
    expect(of(null).isEmpty, isTrue);
    expect(
      of(ClassNote.fromJson({...classJson('2026-12-08', topic: 'س')})).isEmpty,
      isFalse,
    );
  });
}
