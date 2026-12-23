/// `17:00` -> `5:00` (western digits, 12-hour).
String clockOf(String hhmm) {
  final p = hhmm.split(':');
  final h = int.tryParse(p.first);
  if (h == null || p.length < 2) return hhmm;
  return '${h % 12 == 0 ? 12 : h % 12}:${p[1]}';
}

/// `17:00` -> `5:00 م`.
String timeLabelAr(String hhmm) {
  final h = int.tryParse(hhmm.split(':').first);
  return h == null ? hhmm : '${clockOf(hhmm)} ${h < 12 ? 'ص' : 'م'}';
}

/// `17:00` -> `العصر`: the part of the day people say with the hour.
String dayPartAr(String hhmm) => switch (int.tryParse(hhmm.split(':').first)) {
  null => '',
  >= 5 && < 12 => 'الصبح',
  >= 12 && < 15 => 'الضهر',
  >= 15 && < 18 => 'العصر',
  >= 18 && < 20 => 'المغرب',
  _ => 'بالليل',
};

/// `90` -> `ساعة ونص`.
String durationLabelAr(int minutes) => switch (minutes) {
  30 => 'نص ساعة',
  45 => '45 دقيقة',
  60 => 'ساعة',
  75 => 'ساعة وربع',
  90 => 'ساعة ونص',
  120 => 'ساعتين',
  150 => 'ساعتين ونص',
  180 => '3 ساعات',
  240 => '4 ساعات',
  _ => '$minutes دقيقة',
};

/// `1`, `1.5`, `2`: a length in hours for a square; an odd one in minutes, `45 د`.
String hoursFigure(int minutes) => minutes % 60 == 0
    ? '${minutes ~/ 60}'
    : minutes % 30 == 0
    ? '${minutes / 60}'
    : '$minutes د';
