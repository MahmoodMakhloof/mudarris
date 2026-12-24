/// `طالب`, `طالبين`, `5 طلاب`, `12 طالب`.
String studentsAr(int n) => switch (n) {
  1 => 'طالب',
  2 => 'طالبين',
  >= 3 && <= 10 => '$n طلاب',
  _ => '$n طالب',
};

/// `سؤال`, `سؤالين`, `5 أسئلة`, `12 سؤال`.
String questionsAr(int n) => switch (n) {
  1 => 'سؤال',
  2 => 'سؤالين',
  _ => '$n ${questionWordAr(n)}',
};

/// The word under a big figure: `أسئلة` for 3 to 10, `سؤال` otherwise.
String questionWordAr(int n) => n >= 3 && n <= 10 ? 'أسئلة' : 'سؤال';

/// `درجة`, `درجتين`, `5 درجات`, `12 درجة`, `2.5 درجة`; [n] as [markText] writes it.
String marksAr(String n) => switch (int.tryParse(n)) {
  1 => 'درجة',
  2 => 'درجتين',
  final v? when v >= 3 && v <= 10 => '$v درجات',
  _ => '$n درجة',
};

/// `يوم`, `يومين`, `5 أيام`, `12 يوم`; [n] as typed.
String daysAr(String n) => switch (int.tryParse(n)) {
  1 => 'يوم',
  2 => 'يومين',
  final v? when v >= 3 && v <= 10 => '$v أيام',
  _ => '$n يوم',
};
