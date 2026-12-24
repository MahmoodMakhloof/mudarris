import 'package:mudarris_api/mudarris_api.dart';

import '../../core/count_label.dart';
import '../../data/repos/follow_up_repository.dart';
import '../exams/result_labels.dart' show markText;
import '../money/money_labels.dart';

/// A student's month in the words of a message to the family. They fit a boy and a girl alike.

/// `كل الحصص (8)`, `7 من 8`, and `، وتأخير مرتين`; empty without a class.
String attendanceWordsAr(MonthRecord r) {
  if (r.classes == 0) return '';
  final came = r.classes - r.absent;
  return [
    r.absent == 0 ? 'كل الحصص (${r.classes})' : '$came من ${r.classes} حصص',
    if (r.late > 0) 'وتأخير ${timesAr(r.late)}',
  ].join('، ');
}

/// `اتعمل كله (6)`, `4 من 6`; empty without homework.
String homeworkWordsAr(MonthRecord r) => r.homework == 0
    ? ''
    : r.homeworkMissed == 0
    ? 'اتعمل كله (${r.homework})'
    : '${r.homework - r.homeworkMissed} من ${r.homework}';

/// A line for each exam: `كهربية: 27.5 من 30 (92%)`.
String examsWordsAr(MonthRecord r) => [
  for (final e in r.exams)
    '${e.title}: ${markText(e.score)} من ${markText(e.of)} (${e.percent.round()}%)',
].join('\n');

/// One reason as the teacher reads it on the list.
String concernAr(FollowUp f, Concern c) => switch (c) {
  Concern.absent =>
    'غياب آخر ${countAr(f.absentInRow, one: 'حصة', two: 'حصتين', few: 'حصص', many: 'حصة')}',
  Concern.marks =>
    f.marks!.before == null
        ? 'آخر امتحانين ${f.marks!.now.round()}%'
        : 'نزول من ${f.marks!.before!.round()}% لـ${f.marks!.now.round()}%',
  Concern.homework =>
    'الواجب ناقص ${timesAr(f.homework!.missed)} من آخر ${f.homework!.of}',
  Concern.money =>
    'متأخر ${monthsOwedAr(f.money!.months)}: ${egp(f.money!.left)}',
};

/// `شهر`, `شهرين`, `3 شهور`.
String monthsOwedAr(int n) =>
    countAr(n, one: 'شهر', two: 'شهرين', few: 'شهور', many: 'شهر');

/// The reasons as they are said to the family, a line each. Money has its own message.
String concernsForFamilyAr(FollowUp f) => [
  if (f.absentInRow > 0) '- ${concernAr(f, Concern.absent)}.',
  if (f.marks case final m?)
    m.before == null
        ? '- متوسط آخر امتحانين ${m.now.round()}%.'
        : '- متوسط آخر امتحانين ${m.now.round()}% بعد ما كان ${m.before!.round()}%.',
  if (f.homework case final h?)
    '- الواجب ناقص في ${h.missed} من آخر ${h.of} مرات.',
].join('\n');

/// The mark of an average, for its colour: under half, under 65, or fine.
bool isLow(double percent) => percent < FollowUpRepository.marksLow;

/// `Money` that is really owed.
bool owes(Money? m) => m != null && m.piastres > 0;
