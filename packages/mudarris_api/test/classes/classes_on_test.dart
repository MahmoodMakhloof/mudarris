import 'package:mudarris_api/mudarris_api.dart';
import 'package:test/test.dart';

/// Saturday and Tuesday at five, in the centre. 2026-12-26 is a Saturday.
const _week = <WeekSlot>[
  (day: 'saturday', time: '17:00', durationMinutes: 90, location: 'السنتر'),
  (day: 'tuesday', time: '17:00', durationMinutes: 120, location: null),
];

ClassChange _change(
  String date,
  ClassPlan plan, {
  String? newDate,
  String? newTime,
  int? minutes,
}) => ClassChange(
  date: date,
  plan: plan,
  newDate: newDate,
  newTime: newTime,
  durationMinutes: minutes,
);

void main() {
  List<(String, int)> on(String date, [List<ClassChange> changes = const []]) =>
      [
        for (final c in classesOn(date, _week, changes))
          (c.time, c.durationMinutes),
      ];

  test('the timetable alone', () {
    expect(weekdayKeyOf('2026-12-26'), 'saturday');
    expect(weekdayKeyOf('2026-12-29'), 'tuesday');
    expect(on('2026-12-26'), [('17:00', 90)]);
    expect(on('2026-12-27'), isEmpty);
  });

  test('cancelled: not that day, still the week after', () {
    final c = [_change('2026-12-26', ClassPlan.cancelled)];
    expect(on('2026-12-26', c), isEmpty);
    expect(on('2027-01-02', c), [('17:00', 90)]);
  });

  test('moved: gone from its day and held on the other, as long as usual', () {
    final c = [
      _change(
        '2026-12-26',
        ClassPlan.moved,
        newDate: '2026-12-27',
        newTime: '18:30',
      ),
    ];
    expect(on('2026-12-26', c), isEmpty);
    expect(on('2026-12-27', c), [('18:30', 90)]);
    final held = classesOn('2026-12-27', _week, c).single;
    expect(held.location, 'السنتر');
    expect(held.change, same(c.single));
  });

  test('moved within the day, and moved onto a day that has its own', () {
    expect(
      on('2026-12-26', [
        _change(
          '2026-12-26',
          ClassPlan.moved,
          newDate: '2026-12-26',
          newTime: '20:00',
          minutes: 60,
        ),
      ]),
      [('20:00', 60)],
    );
    expect(
      on('2026-12-29', [
        _change(
          '2026-12-26',
          ClassPlan.moved,
          newDate: '2026-12-29',
          newTime: '19:30',
        ),
      ]),
      [('17:00', 120), ('19:30', 90)],
    );
  });

  test('one more class, beside the day’s own or alone', () {
    final c = [_change('2026-12-25', ClassPlan.extra, newTime: '14:00')];
    expect(on('2026-12-25', c), [('14:00', 90)]);
    expect(
      on('2026-12-26', [
        _change('2026-12-26', ClassPlan.extra, newTime: '14:00'),
      ]),
      [('14:00', 90), ('17:00', 90)],
    );
  });

  test('a plan a newer server may send changes nothing', () {
    final c = ClassChange.fromJson({'date': '2026-12-26', 'plan': 'online'});
    expect(c.plan, ClassPlan.unknown);
    expect(on('2026-12-26', [c]), [('17:00', 90)]);
    expect(ClassChange.of({'date': '2026-12-26', 'plan': null}), isNull);
  });

  test(
    'the next class: on now, later today, or the first day that has one',
    () {
      HeldClass? next(int minute, [List<ClassChange> c = const []]) =>
          nextClass(
            today: '2026-12-26',
            minute: minute,
            week: _week,
            changes: c,
          );
      expect(next(16 * 60)!.date, '2026-12-26');
      // Half an hour left of it.
      expect(next(18 * 60)!.date, '2026-12-26');
      expect(next(18 * 60 + 30)!.date, '2026-12-29');
      expect(
        next(0, [_change('2026-12-26', ClassPlan.cancelled)])!.date,
        '2026-12-29',
      );
      expect(
        nextClass(
          today: '2026-12-26',
          minute: 0,
          week: const [],
          changes: const [],
        ),
        isNull,
      );
    },
  );
}
