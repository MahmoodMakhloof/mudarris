/// `طالب`, `طالبين`, `5 طلاب`, `12 طالب`.
String studentsAr(int n) => switch (n) {
  1 => 'طالب',
  2 => 'طالبين',
  >= 3 && <= 10 => '$n طلاب',
  _ => '$n طالب',
};

/// `يوم`, `يومين`, `5 أيام`, `12 يوم`; [n] as typed.
String daysAr(String n) => switch (int.tryParse(n)) {
  1 => 'يوم',
  2 => 'يومين',
  final v? when v >= 3 && v <= 10 => '$v أيام',
  _ => '$n يوم',
};
