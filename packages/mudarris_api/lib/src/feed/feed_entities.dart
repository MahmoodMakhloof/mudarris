import 'attendance.dart';
import 'billing_calendar.dart';
import 'class_days.dart';
import 'exam_results.dart';
import 'exams.dart';
import 'expenses.dart';
import 'feed_json.dart';
import 'groups.dart';
import 'homework.dart';
import 'invoice_adjustments.dart';
import 'invoices.dart';
import 'lessons.dart';
import 'money_conflicts.dart';
import 'payment_events.dart';
import 'pending_registrations.dart';
import 'question_bank.dart';
import 'student_credits.dart';
import 'students.dart';
import 'teacher_links.dart';
import 'teacher_profiles.dart';
import 'billing_summary.dart';

final Map<String, FeedRow Function(Map<String, dynamic>)> _decoders = {
  'students': StudentRow.fromJson,
  'groups': GroupRow.fromJson,
  'lessons': LessonRow.fromJson,
  'question_bank': QuestionRow.fromJson,
  'exams': ExamRow.fromJson,
  'exam_results': ExamResultRow.fromJson,
  'teacher_profiles': TeacherProfileRow.fromJson,
  'teacher_links': TeacherLinkRow.fromJson,
  'attendance': AttendanceRow.fromJson,
  'homework': HomeworkRow.fromJson,
  'class_days': ClassDayRow.fromJson,
  'pending_registrations': PendingRegistrationRow.fromJson,
  'invoices': InvoiceRow.fromJson,
  'invoice_adjustments': InvoiceAdjustmentRow.fromJson,
  'billing_calendar': BillingCalendarRow.fromJson,
  'payment_events': PaymentEventRow.fromJson,
  'student_credits': StudentCreditRow.fromJson,
  'money_conflicts': MoneyConflictRow.fromJson,
  'expenses': ExpenseRow.fromJson,
  'tenant_billing_summary': BillingSummary.fromJson,
};

/// Every feed entity name in docs/SYNC_PROTOCOL.md "Feed entities" (= server table names).
final Set<String> kFeedEntities = Set.unmodifiable(_decoders.keys);

/// The typed view of an upsert's `data`, or null for an entity this client does not know
/// (the applier skips it; the cursor still advances).
FeedRow? decodeFeedRow(String entity, Map<String, dynamic> data) =>
    _decoders[entity]?.call(data);
