import 'package:mudarris_api/mudarris_api.dart';

/// The essay questions [userId] works on.
///
/// Whoever may read every file (the owner, `run_exams`, `create_exams`: [seesAll])
/// sees every essay. A grader sees only their assigned questions:
/// - the exam names no graders: every essay (nobody is scoped);
/// - their entry lists questions: those only;
/// - their entry is empty (just added, nothing assigned yet): every essay;
/// - graders are named and they are not among them: none (fails closed).
/// Cancelled essays need no grading and are left out.
List<ExamFileQuestion> essaysFor({
  required List<ExamFileQuestion> essays,
  required List<EssayGrader> graders,
  required String userId,
  required bool seesAll,
}) {
  final live = [
    for (final q in essays)
      if (!q.cancelled && q.type == QuestionType.essay) q,
  ];
  if (seesAll || graders.isEmpty) return live;
  final mine = graders.where((g) => g.staffId == userId);
  if (mine.isEmpty) return const [];
  final ids = mine.first.questionIds.toSet();
  if (ids.isEmpty) return live;
  return [
    for (final q in live)
      if (ids.contains(q.id)) q,
  ];
}
