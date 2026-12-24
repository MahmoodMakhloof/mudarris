import 'package:mudarris_api/mudarris_api.dart';

import '../../core/teacher_copy.dart';
import '../../data/repos/exam_results_repository.dart';
import 'result_labels.dart';

/// Places on the list, and names at most: with an easy exam half of the class is first.
const _places = 5;
const _names = 10;

/// Who is on the list, best first; empty when there is no list worth sending, or while an essay still waits for its mark
/// and the places can change. Only praise goes on a group's chat: a mark under half is never there, whatever its place.
List<ExamResultRow> _top(List<ResultEntry> results, Map<String, String> names) {
  final ranked = [
    for (final e in results)
      if (e.row.rank != null && names.containsKey(e.row.studentId)) e.row,
  ];
  if (ranked.length < 3 ||
      results.any((e) => e.row.essaysGraded < e.row.essaysTotal)) {
    return const [];
  }
  return [
    for (final r in ranked)
      if (r.rank! <= _places && r.percentage.hundredths >= 5000) r,
  ]..sort((a, b) => a.rank!.compareTo(b.rank!));
}

bool hasTopStudents(List<ResultEntry> results, Map<String, String> names) =>
    _top(results, names).isNotEmpty;

/// The best of [exam] in words for the group's own chat: the first five places, a name and a mark each. Null without one.
String? topStudentsAr({
  required ExamRow exam,
  required List<ResultEntry> results,
  required Map<String, String> names,
  required TeacherCopy copy,
}) {
  final top = _top(results, names);
  if (top.isEmpty) return null;
  return [
    'أوائل امتحان «${exam.title}»',
    for (final r in top.take(_names))
      '${r.rank}. ${names[r.studentId]} (${shortScore(r)})',
    if (top.length > _names) 'وغيرهم كتير.',
    'مبروك ليهم، والمرة الجاية الدور على الكل.',
    copy.titleWithName,
  ].join('\n');
}
