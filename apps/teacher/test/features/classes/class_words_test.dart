import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/features/classes/class_words.dart';

import '../../support/fake_classes.dart';
import '../../support/fake_groups.dart';

const _g1 = '00000000-0000-4000-8000-000000000001';
const _g2 = '00000000-0000-4000-8000-000000000002';

/// Saturday at five for an hour and a half. 2026-12-05 is a Saturday.
GroupRow _group([String id = _g1, String name = 'تالتة ثانوي']) =>
    GroupRow.fromJson(groupJson(id, name: name));

LessonRow _lesson(
  String name,
  int order, {
  String stage = 'secondary',
  String? grade = '3rd_secondary',
}) => LessonRow.fromJson({
  'id': 'l$order',
  'subject': 'math',
  'stage': stage,
  'gradeYear': grade,
  'term': null,
  'name': name,
  'sortOrder': order,
});

void main() {
  const moved = ClassChange(
    date: '2026-12-05',
    plan: ClassPlan.moved,
    newDate: '2026-12-06',
    newTime: '18:30',
    note: 'القاعة مش فاضية.',
  );
  const cancelled = ClassChange(date: '2026-12-05', plan: ClassPlan.cancelled);

  test('what is said to the group about a change', () {
    String say(ClassChange c) => changeMessage(_group(), c);
    expect(say(cancelled), 'تالتة ثانوي\nحصة السبت 5 ديسمبر اتلغت.');
    expect(
      say(moved),
      'تالتة ثانوي\nحصة السبت 5 ديسمبر بقت يوم الأحد 6 ديسمبر الساعة 6:30 م.\n'
      'القاعة مش فاضية.',
    );
    expect(
      say(
        const ClassChange(
          date: '2026-12-05',
          plan: ClassPlan.moved,
          newDate: '2026-12-05',
          newTime: '20:00',
        ),
      ),
      'تالتة ثانوي\nحصة السبت 5 ديسمبر بقت الساعة 8:00 م.',
    );
    expect(
      say(
        const ClassChange(
          date: '2026-12-11',
          plan: ClassPlan.extra,
          newTime: '14:00',
        ),
      ),
      'تالتة ثانوي\nفيه حصة زيادة يوم الجمعة 11 ديسمبر الساعة 2:00 م.',
    );
  });

  test('what is said to the group about a class', () {
    expect(
      classMessage(
        _group(),
        '2026-12-05',
        topic: 'الدوال',
        homework: 'ص 40\nمن 1 لـ10',
      ),
      'تالتة ثانوي\nحصة السبت 5 ديسمبر\nاتشرح: الدوال\nالواجب: ص 40\nمن 1 لـ10',
    );
    expect(
      classMessage(_group(), '2026-12-05', homework: ' ص 40 '),
      'تالتة ثانوي\nحصة السبت 5 ديسمبر\nالواجب: ص 40',
    );
    expect(
      chatPickerUri('أ & ب').toString(),
      'https://wa.me/?text=%D8%A3%20%26%20%D8%A8',
    );
  });

  test('the classes to come, the ones not held in their places', () {
    final list = comingClasses(
      _group(),
      const [
        moved,
        ClassChange(date: '2026-12-12', plan: ClassPlan.cancelled),
        ClassChange(
          date: '2026-12-11',
          plan: ClassPlan.extra,
          newTime: '14:00',
        ),
      ],
      today: '2026-12-04',
      minute: 0,
      days: 15,
    );
    expect(
      [for (final c in list) (c.date, c.time, c.held != null)],
      [
        ('2026-12-05', '17:00', false),
        ('2026-12-06', '18:30', true),
        ('2026-12-11', '14:00', true),
        ('2026-12-12', '17:00', false),
        ('2026-12-19', '17:00', true),
      ],
    );
    expect(list[1].change, same(moved));
    expect(changeLineAr(list[0].change!), 'اتنقلت ليوم الأحد 6 ديسمبر، 6:30 م');
    expect(changeLineAr(list[3].change!), 'اتلغت');
  });

  test('a class of today that is over is not to come', () {
    List<String> at(int minute) => [
      for (final c in comingClasses(
        _group(),
        const [],
        today: '2026-12-05',
        minute: minute,
        days: 7,
      ))
        c.date,
    ];
    expect(at(18 * 60 + 29), ['2026-12-05', '2026-12-12']);
    expect(at(18 * 60 + 30), ['2026-12-12']);
  });

  test('another group at the same hour', () {
    String? busy(String date, String time, {int? minutes}) => busyWith(
      [_group(), _group(_g2, 'تانية')],
      [
        classDay(
          _g2,
          '2026-12-12',
          plan: ClassPlan.moved,
          newDate: '2026-12-13',
          newTime: '18:00',
        ),
      ],
      group: _group(),
      date: date,
      time: time,
      minutes: minutes,
    );
    expect(busy('2026-12-05', '18:00'), 'تانية، 5:00 م');
    // Right after it, and right before it.
    expect(busy('2026-12-05', '18:30'), isNull);
    expect(busy('2026-12-05', '15:30'), isNull);
    expect(busy('2026-12-05', '15:30', minutes: 120), 'تانية، 5:00 م');
    // It moved away, and is where it moved to.
    expect(busy('2026-12-12', '17:00'), isNull);
    expect(busy('2026-12-13', '17:00'), 'تانية، 6:00 م');
  });

  test('where the group stopped, and what it owes', () {
    final days = [
      classDay(_g1, '2026-12-05', topic: 'ج', homework: 'ص 3'),
      classDay(_g1, '2026-11-28', topic: 'ب'),
      classDay(_g1, '2026-11-21', topic: 'أ', homework: 'ص 1'),
      classDay(_g1, '2026-11-14', plan: ClassPlan.cancelled),
    ];
    final last = lastBefore(days, '2026-12-05');
    expect(last.topic!.topic, 'ب');
    expect(last.homework!.homework, 'ص 1');
    expect(lastBefore(days, '2026-11-14').topic, isNull);
  });

  test('the lessons of the grade, from the one after the last taught', () {
    final lessons = [
      _lesson('3', 3),
      _lesson('1', 1),
      _lesson('2', 2, grade: null),
      _lesson('of another grade', 4, grade: '2nd_secondary'),
      _lesson('of another stage', 5, stage: 'preparatory', grade: null),
    ];
    expect(nextLessons(lessons, _group()), ['1', '2', '3']);
    expect(nextLessons(lessons, _group(), after: '1'), ['2', '3', '1']);
    expect(nextLessons(lessons, _group(), after: 'غيره'), ['1', '2', '3']);
  });
}
