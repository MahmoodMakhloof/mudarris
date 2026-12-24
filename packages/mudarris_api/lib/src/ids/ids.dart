import 'package:uuid/uuid.dart';

/// Natural-key ids, byte-for-byte equal to the API's (uuid v5, lowercase). Every uuid argument is
/// lowercased before hashing, exactly as the API does; dates and months are hashed as given.
///
/// Sources of truth: apps/api/src/sessions/session-ids.ts, src/money/money-ids.ts,
/// src/exams/exam-ids.ts. Golden vectors: test/fixtures/id_vectors.json.

/// `SESSION_ID_NAMESPACE` in session-ids.ts.
const sessionIdNamespace = '6f1d7c1e-2a9b-4c55-9a51-3f0d6f2b8e10';

/// `MONEY_ID_NAMESPACE` in money-ids.ts.
const moneyIdNamespace = '3c9a5e0f-8d27-4b6e-a1f4-52e07b9d6c13';

/// `EXAM_ID_NAMESPACE` in exam-ids.ts.
const examIdNamespace = 'a8e2c4d1-5b7f-4e93-8c16-2d9f0b3e7a54';

const _uuid = Uuid();

String _v5(String namespace, String name) =>
    _uuid.v5(namespace, name).toLowerCase();

/// The kind of a session mark; its [name] is the API's `kind` string.
enum SessionKind { attendance, homework }

/// Attendance/homework mark row: uuid v5 of `<kind>|<studentId>|<groupId>|<date>`.
String sessionRowId(
  SessionKind kind,
  String studentId,
  String groupId,
  String date,
) => _v5(
  sessionIdNamespace,
  '${kind.name}|${studentId.toLowerCase()}|${groupId.toLowerCase()}|$date',
);

/// A class's log and its change of plan: uuid v5 of `class|<groupId>|<date>`.
String classDayId(String groupId, String date) =>
    _v5(sessionIdNamespace, 'class|${groupId.toLowerCase()}|$date');

/// Invoice: uuid v5 of `invoice|<studentId>|<YYYY-MM>`.
String invoiceId(String studentId, String month) =>
    _v5(moneyIdNamespace, 'invoice|${studentId.toLowerCase()}|$month');

/// Billing calendar row: uuid v5 of `billing_calendar|<YYYY-MM>`.
String calendarRowId(String month) =>
    _v5(moneyIdNamespace, 'billing_calendar|$month');

/// Restore event appended by `money_conflict.resolve` restore_payment: uuid v5 of
/// `<commandId>|<restoredEventId>`.
String restoreEventId(String commandId, String restoredEventId) => _v5(
  moneyIdNamespace,
  '${commandId.toLowerCase()}|${restoredEventId.toLowerCase()}',
);

/// Exam question: uuid v5 of `exam_question|<examId>|<bankQuestionId>`.
String examQuestionId(String examId, String bankQuestionId) => _v5(
  examIdNamespace,
  'exam_question|${examId.toLowerCase()}|${bankQuestionId.toLowerCase()}',
);

/// Exam result (one per exam and student): uuid v5 of `exam_result|<examId>|<studentId>`.
String examResultId(String examId, String studentId) => _v5(
  examIdNamespace,
  'exam_result|${examId.toLowerCase()}|${studentId.toLowerCase()}',
);

/// A new client-created id: lowercase uuid v7.
String newId() => _uuid.v7().toLowerCase();
