import 'package:mudarris_family/data/etag_cache.dart';

const examsPath = '/family/exams';

/// One list item. [i] orders newest first: the larger [i], the older.
Map<String, Object?> examItem(
  int i, {
  String? status,
  String? score = '17.00',
  String? total = '20.00',
  num? percent = 85,
  String? submittedAt,
}) => {
  'examId': 'ex-$i',
  'title': 'امتحان $i',
  'subject': 'رياضيات',
  'examDate': '2026-11-${(28 - i % 27).toString().padLeft(2, '0')}',
  'status': status ?? 'graded',
  'score': score,
  'totalMarks': total,
  'percent': percent,
  'submittedAt':
      submittedAt ??
      '2026-11-${(28 - i % 27).toString().padLeft(2, '0')}T10:00:00.123Z',
};

Map<String, Object?> examList(
  List<Map<String, Object?>> items, {
  List<num> trend = const [],
}) => {
  'items': items,
  'trend': [
    for (var i = 0; i < trend.length; i++)
      {
        'examId': 'ex-$i',
        'title': 'اختبار ${i + 1}',
        'date': '2026-11-${(i * 7 + 1).toString().padLeft(2, '0')}',
        'percent': trend[i],
      },
  ],
};

/// The body key for the page after [before].
String pageKey({String? before, int limit = 20}) =>
    cacheKey(examsPath, {'limit': '$limit', 'before': ?before});

/// Question [n] of the student's own paper.
Map<String, Object?> examAnswer(
  int n, {
  String kind = 'mcq',
  bool answered = true,
  bool? correct = false,
  String? marks = '0.00',
  String max = '1.00',
  String? note,
}) => {
  'questionId': 'q$n',
  'number': n,
  'kind': kind,
  'answered': answered,
  'correct': correct,
  'marks': marks,
  'maxMarks': max,
  'note': note,
};

Map<String, Object?> examDetail(
  String id, {
  String status = 'graded',
  String? score = '17.00',
  String? total = '20.00',
  num? percent = 85,
  List<Map<String, Object?>>? answers,
  List<String> urls = const [],
}) => {
  ...examItem(1, status: status, score: score, total: total, percent: percent),
  'examId': id,
  'answers':
      answers ??
      [
        examAnswer(1, kind: 'mcq', correct: true, marks: '2.00', max: '2.00'),
        examAnswer(2, kind: 'numeric', correct: false, max: '3.00'),
        examAnswer(3, kind: 'essay', correct: null, marks: null, max: '5.00'),
      ],
  'gradedPaperUrls': urls,
};
