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
      {'examId': 'ex-$i', 'percent': trend[i]},
  ],
};

/// The body key for the page after [before].
String pageKey({String? before, int limit = 20}) =>
    cacheKey(examsPath, {'limit': '$limit', 'before': ?before});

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
        {
          'questionId': 'q1',
          'kind': 'mcq',
          'correct': true,
          'marks': '2.00',
          'maxMarks': '2.00',
        },
        {
          'questionId': 'q2',
          'kind': 'numeric',
          'correct': false,
          'marks': '0.00',
          'maxMarks': '3.00',
        },
        {
          'questionId': 'q3',
          'kind': 'essay',
          'correct': null,
          'marks': null,
          'maxMarks': '5.00',
        },
      ],
  'gradedPaperUrls': urls,
};
