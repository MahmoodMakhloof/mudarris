import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/core/day_label.dart';
import 'package:mudarris_teacher/core/pick_sheets.dart';
import 'package:mudarris_teacher/core/time_label.dart';
import 'package:mudarris_teacher/features/groups/group_labels.dart';

ScheduleItem at(String day, String time) =>
    ScheduleItem(day: day, time: time, durationMinutes: 60);

void main() {
  test('hours are said as people say them', () {
    expect(timeLabelAr('17:00'), '5:00 م');
    expect(timeLabelAr('09:30'), '9:30 ص');
    expect(timeLabelAr('12:15'), '12:15 م');
    expect(timeLabelAr('00:00'), '12:00 ص');
    expect(clockOf('17:05'), '5:05');
    expect(dayPartAr('10:00'), 'الصبح');
    expect(dayPartAr('17:00'), 'العصر');
  });

  test('a week in one line: days at one hour share it', () {
    expect(scheduleSummary([at('saturday', '17:00')]), 'السبت 5:00 م');
    expect(
      scheduleSummary([at('saturday', '17:00'), at('tuesday', '17:00')]),
      'السبت والثلاثاء 5:00 م',
    );
    expect(
      scheduleSummary([at('saturday', '17:00'), at('tuesday', '18:30')]),
      'السبت 5:00 م، الثلاثاء 6:30 م',
    );
  });

  test('a new group is named after its grade and days', () {
    const grade = '3rd_secondary';
    final week = [at('saturday', '17:00'), at('tuesday', '17:00')];
    expect(suggestGroupName(null, week), '');
    expect(suggestGroupName(grade, const []), 'تالتة ثانوي');
    const name = 'تالتة ثانوي – السبت والثلاثاء';
    expect(suggestGroupName(grade, week), name);
    // Two classes on the same days are told apart by the hour.
    expect(suggestGroupName(grade, week, taken: [name]), '$name 5:00 م');
  });

  test('days near today are named', () {
    expect(
      nearDayLabelAr('2026-12-05', '2026-12-05'),
      'النهارده، السبت 5 ديسمبر',
    );
    expect(nearDayLabelAr('2026-12-06', '2026-12-05'), 'بكرة، الأحد 6 ديسمبر');
    expect(
      nearDayLabelAr('2026-12-04', '2026-12-05'),
      'امبارح، الجمعة 4 ديسمبر',
    );
    expect(nearDayLabelAr('2026-12-09', '2026-12-05'), 'الأربعاء 9 ديسمبر');
    expect(shortDayAr('2026-12-05'), '5 ديسمبر');
    expect(fullDayAr('2026-12-05'), '5 ديسمبر 2026');
    expect(fullDayAr('soon'), 'soon');
  });
}
