/// المزيد > الامتحانات. Every page is nested under `/more/exams`, so `_moreRedirect`
/// matches them by section prefix: the section needs `view_exams`, the authoring pages
/// (form, questions) need `create_exams` on top. `/more/exams/bank/...` belongs to the
/// question bank (the longest entry route owns it).
const kExamsRoute = '/more/exams';
const kNewExamRoute = '$kExamsRoute/new';
const kViewExams = 'view_exams';
const kCreateExamsPerm = 'create_exams';
const kRunExams = 'run_exams';

String examRoute(String id) => '$kExamsRoute/$id';
String examEditRoute(String id) => '$kExamsRoute/$id/edit';
String examQuestionsRoute(String id) => '$kExamsRoute/$id/questions';

const _uuid = '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}';
final _viewPage = RegExp('^$kExamsRoute/$_uuid\$');
final _authoringPage = RegExp('^$kExamsRoute/$_uuid/(edit|questions)\$');

/// The permission a nested exam page needs; null for an unknown page (the router
/// then sends the user to the section page, failing closed).
String? examsNestedPermission(String location) {
  if (location == kNewExamRoute || _authoringPage.hasMatch(location)) {
    return kCreateExamsPerm;
  }
  if (_viewPage.hasMatch(location)) return kViewExams;
  return null;
}
