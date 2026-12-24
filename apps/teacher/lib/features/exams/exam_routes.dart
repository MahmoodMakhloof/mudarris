/// المزيد > الامتحانات. Every page is nested under `/more/exams`, so `_moreRedirect`
/// matches them by section prefix: the section needs `view_exams`, the authoring pages
/// (form, questions) need `create_exams` on top, results need `view_results` and the
/// grading pages (paper sheets, essays) need `grade_exams`. `/more/exams/bank/...` belongs to the
/// question bank (the longest entry route owns it).
const kExamsRoute = '/more/exams';
const kNewExamRoute = '$kExamsRoute/new';
const kViewExams = 'view_exams';
const kCreateExamsPerm = 'create_exams';
const kRunExams = 'run_exams';
const kViewResults = 'view_results';
const kGradeExams = 'grade_exams';

String examRoute(String id) => '$kExamsRoute/$id';
String examEditRoute(String id) => '$kExamsRoute/$id/edit';
String examQuestionsRoute(String id) => '$kExamsRoute/$id/questions';
String examResultsRoute(String id) => '$kExamsRoute/$id/results';
String examResultRoute(String id, String studentId) =>
    '$kExamsRoute/$id/results/$studentId';
String examPaperRoute(String id) => '$kExamsRoute/$id/paper';
String examPaperSheetRoute(String id, String studentId) =>
    '$kExamsRoute/$id/paper/$studentId';
String examEssaysRoute(String id) => '$kExamsRoute/$id/essays';
String examLiveRoute(String id) => '$kExamsRoute/$id/live';
String examPrintRoute(String id) => '$kExamsRoute/$id/print';
String examScanRoute(String id) => '$kExamsRoute/$id/scan';

const _uuid = '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}';
final _viewPage = RegExp('^$kExamsRoute/$_uuid\$');
final _authoringPage = RegExp('^$kExamsRoute/$_uuid/(edit|questions)\$');
final _resultsPage = RegExp('^$kExamsRoute/$_uuid/results(/$_uuid)?\$');
final _livePage = RegExp('^$kExamsRoute/$_uuid/live\$');
final _printPage = RegExp('^$kExamsRoute/$_uuid/print\$');
final _scanPage = RegExp('^$kExamsRoute/$_uuid/scan\$');
final _gradingPage = RegExp('^$kExamsRoute/$_uuid/(paper(/$_uuid)?|essays)\$');

/// Whether [location] is the page of an exam that is running.
bool isExamLivePage(String location) => _livePage.hasMatch(location);

/// The permission a nested exam page needs; null for an unknown page (the router
/// then sends the user to the section page, failing closed).
String? examsNestedPermission(String location) {
  if (location == kNewExamRoute || _authoringPage.hasMatch(location)) {
    return kCreateExamsPerm;
  }
  if (_livePage.hasMatch(location)) return kRunExams;
  // The questions with their answers are on it.
  if (_printPage.hasMatch(location)) return kRunExams;
  if (_scanPage.hasMatch(location)) return kGradeExams;
  if (_viewPage.hasMatch(location)) return kViewExams;
  if (_resultsPage.hasMatch(location)) return kViewResults;
  if (_gradingPage.hasMatch(location)) return kGradeExams;
  return null;
}
