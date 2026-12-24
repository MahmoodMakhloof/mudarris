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

/// A count with its noun the way it is said: [one], [two], `3 [few]` up to ten, then `11 [many]`.
String countAr(
  int n, {
  required String one,
  required String two,
  required String few,
  required String many,
}) => switch (n) {
  1 => one,
  2 => two,
  >= 3 && <= 10 => '$n $few',
  _ => '$n $many',
};

/// `صفحة واحدة`, `صفحتين`, `3 صفحات`, `12 صفحة`.
String pagesAr(int n) =>
    countAr(n, one: 'صفحة واحدة', two: 'صفحتين', few: 'صفحات', many: 'صفحة');

/// `دفعة واحدة`, `دفعتين`, `3 دفعات`, `12 دفعة`.
String paymentsAr(int n) =>
    countAr(n, one: 'دفعة واحدة', two: 'دفعتين', few: 'دفعات', many: 'دفعة');

/// `بطاقة واحدة`, `بطاقتين`, `3 بطاقات`, `12 بطاقة`.
String cardsAr(int n) => countAr(
  n,
  one: 'بطاقة واحدة',
  two: 'بطاقتين',
  few: 'بطاقات',
  many: 'بطاقة',
);

/// `ورقة واحدة`, `ورقتين`, `3 ورقات`, `12 ورقة`.
String sheetsAr(int n) =>
    countAr(n, one: 'ورقة واحدة', two: 'ورقتين', few: 'ورقات', many: 'ورقة');

/// `فاتورة`, `فاتورتين`, `3 فواتير`, `12 فاتورة`; none is `مفيش فواتير`.
String invoicesAr(int n) => n == 0
    ? 'مفيش فواتير'
    : countAr(n, one: 'فاتورة', two: 'فاتورتين', few: 'فواتير', many: 'فاتورة');

/// `نسخة واحدة`, `نسختين`, `3 نسخ`, `12 نسخة`.
String copiesAr(int n) =>
    countAr(n, one: 'نسخة واحدة', two: 'نسختين', few: 'نسخ', many: 'نسخة');

/// `مرة`, `مرتين`, `3 مرات`, `12 مرة`.
String timesAr(int n) =>
    countAr(n, one: 'مرة', two: 'مرتين', few: 'مرات', many: 'مرة');
