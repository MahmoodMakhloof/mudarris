/// المزيد > الامتحانات > بنك الأسئلة. Every page is nested under `/more/exams`,
/// so `_moreRedirect` matches them by section prefix (the longest entry route
/// wins) and holds each one to `create_exams` on top.
const kQuestionBankRoute = '/more/exams/bank';
const kBankQuestionsRoute = '$kQuestionBankRoute/questions';
const kNewBankQuestionRoute = '$kBankQuestionsRoute/new';

String bankLessonRoute(String lessonId) =>
    '$kQuestionBankRoute/lessons/$lessonId';

String newLessonQuestionRoute(String lessonId) =>
    '${bankLessonRoute(lessonId)}/new';

String bankQuestionRoute(String questionId) =>
    '$kBankQuestionsRoute/$questionId';

const _uuid = '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}';
final _bankPages = RegExp(
  '^$kQuestionBankRoute(/questions(/new|/$_uuid)?|/lessons/$_uuid(/new)?)?\$',
);

/// The permission every question bank page needs (on top of nothing else: the
/// server guards the bank feed, commands and image URLs with `create_exams`);
/// null for an unknown page, which the router then sends to the section page
/// (fails closed).
String? questionBankNestedPermission(String location) =>
    _bankPages.hasMatch(location) ? 'create_exams' : null;
