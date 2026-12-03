import 'package:mudarris_api/mudarris_api.dart';

import '../../core/egypt_defaults.dart';

/// Permission of the whole question bank (lessons and questions): the server's
/// `create_exams` guards the bank feed, the commands and the image URLs.
const kCreateExams = 'create_exams';

const Map<String, String> kQuestionTypeLabels = {
  'mcq': 'اختيار من متعدد',
  'numeric': 'إجابة رقمية',
  'essay': 'مقالي',
};

const Map<String, String> kDifficultyLabels = {
  'easy': 'سهل',
  'medium': 'متوسط',
  'hard': 'صعب',
};

const Map<String, String> kStageLabels = {
  'primary': 'ابتدائي',
  'preparatory': 'إعدادي',
  'secondary': 'ثانوي',
};

String questionTypeLabel(QuestionType t) =>
    kQuestionTypeLabels[t.wire] ?? 'سؤال';

String difficultyLabel(Difficulty? d) =>
    d == null ? '' : (kDifficultyLabels[d.wire] ?? '');

/// `الصف الثالث الثانوي · الترم الأول`, whatever of it the lesson or question has.
String scopeLabel({String? grade, String? stage, String? term}) => [
  if (grade != null)
    EgyptDefaults.grades[grade] ?? grade
  else if (stage != null)
    kStageLabels[stage] ?? stage,
  if (term != null) EgyptDefaults.terms[term] ?? term,
].join(' · ');
