import 'package:mudarris_api/mudarris_api.dart';

/// Arabic day names for the schedule keys.
const Map<String, String> kDayLabels = {
  'saturday': 'السبت',
  'sunday': 'الأحد',
  'monday': 'الاثنين',
  'tuesday': 'الثلاثاء',
  'wednesday': 'الأربعاء',
  'thursday': 'الخميس',
  'friday': 'الجمعة',
};

const Map<String, String> kStageLabels = {
  'primary': 'الابتدائية',
  'preparatory': 'الإعدادية',
  'secondary': 'الثانوية',
};

/// `السبت 17:00` slots joined by `، `.
String scheduleSummary(List<ScheduleItem> items) => items
    .map((i) => '${kDayLabels[i.day] ?? i.day} ${i.time}')
    .join('، ');
