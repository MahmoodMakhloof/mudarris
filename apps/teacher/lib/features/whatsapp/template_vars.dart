import 'package:mudarris_api/mudarris_api.dart';

import '../../core/teacher_copy.dart';
import '../../data/repos/follow_up_repository.dart';
import '../../data/repos/money_repository.dart' show InvoiceExtra;
import '../followup/record_words.dart';
import '../groups/group_labels.dart' show scheduleSummary;
import '../money/money_labels.dart';
import 'templates_repository.dart';

/// The variables a template may use, brace included.
const kVarStudent = '{اسم_الطالب}';
const kVarGuardian = '{اسم_ولي_الأمر}';
const kVarGroup = '{المجموعة}';

/// The days and hours of the group.
const kVarSchedule = '{الميعاد}';
const kVarMonth = '{الشهر}';
const kVarAmount = '{المبلغ}';
const kVarRemaining = '{المتبقي}';

/// What of the remaining is a booklet or a book, by name.
const kVarExtras = '{إضافي}';

/// Where the fees are transferred to; empty when the teacher named nothing.
const kVarPayTo = '{التحويل}';
const kVarTeacher = '{المدرس}';

/// Exam-result sends also know the exam and the score.
const kVarExam = '{الامتحان}';
const kVarScore = '{الدرجة}';

/// A month report's figures, and what a student is followed up about. Of a homework that was not done, the homework itself.
const kVarAttendance = '{الحضور}';
const kVarHomework = '{الواجب}';
const kVarExams = '{الامتحانات}';
const kVarConcern = '{المتابعة}';

const kTemplateVariables = <String>[
  kVarStudent,
  kVarGuardian,
  kVarGroup,
  kVarSchedule,
  kVarMonth,
  kVarAmount,
  kVarRemaining,
  kVarExtras,
  kVarPayTo,
  kVarTeacher,
  kVarExam,
  kVarScore,
  kVarAttendance,
  kVarHomework,
  kVarExams,
  kVarConcern,
];

/// The variables that can have a value in a text of [kind], which are the ones offered while it is edited.
List<String> variablesOf(TemplateKind kind) => [
  kVarStudent,
  kVarGuardian,
  kVarGroup,
  ...switch (kind) {
    TemplateKind.paymentReminder => const [
      kVarMonth,
      kVarAmount,
      kVarRemaining,
      kVarExtras,
      kVarPayTo,
    ],
    TemplateKind.absence => const <String>[],
    TemplateKind.homework => const [kVarHomework],
    TemplateKind.examResult => const [kVarExam, kVarScore],
    TemplateKind.followUp => const [kVarConcern, kVarRemaining],
    TemplateKind.monthReport => const [
      kVarMonth,
      kVarAttendance,
      kVarHomework,
      kVarExams,
      kVarRemaining,
    ],
    TemplateKind.registration => const [kVarSchedule],
    TemplateKind.custom => const [
      kVarSchedule,
      kVarMonth,
      kVarAmount,
      kVarRemaining,
      kVarPayTo,
      kVarExam,
      kVarScore,
    ],
  },
  kVarTeacher,
];

/// A student who is not there, so that a text can be read the way it arrives.
const kSampleValues = <String, String>{
  kVarStudent: 'أحمد علي',
  kVarGuardian: 'علي حسن',
  kVarGroup: 'تالتة ثانوي، السبت',
  kVarSchedule: 'السبت 5:00 م',
  kVarMonth: 'نوفمبر 2026',
  kVarAmount: '300 ج.م',
  kVarRemaining: '150 ج.م',
  kVarPayTo: 'محفظة 01012345678',
  kVarExam: 'الباب التاني',
  kVarScore: '18/20 (90%)',
  kVarAttendance: '7 من 8',
  kVarHomework: '6 من 8',
  kVarExams: '- الباب التاني: 18/20',
  kVarConcern: '- غياب آخر حصتين.',
};

/// Shown when neither the guardian's nor the student's number is a valid
/// Egyptian mobile; no link is ever built then.
const kInvalidPhoneAr =
    'مفيش رقم موبايل صحيح لولي الأمر أو الطالب. عدّل الرقم في بيانات الطالب.';

final _token = RegExp(r'\{[^{}\s][^{}]*\}');

/// Fills [template] from [values] (keyed by the braced variable).
///
/// - An unknown `{...}` stays literal.
/// - A known variable with no (or a null) value renders empty.
/// - A line that held a variable and is blank after filling is dropped, with
///   the label line above it (one ending in `:`) and the blank separator the
///   removed block would leave, so an absent value never leaves a dangling
///   «الشهر:». So is a line whose own label is all that is left of it.
/// - A value is inserted as is; it is never scanned for variables again.
String renderTemplate(String template, Map<String, String?> values) {
  final out = <String>[];
  for (final line in template.split('\n')) {
    var hadKnown = false, filled = false;
    final rendered = line.replaceAllMapped(_token, (m) {
      final token = m.group(0)!;
      if (!kTemplateVariables.contains(token)) return token;
      hadKnown = true;
      final value = values[token] ?? '';
      if (value.isNotEmpty) filled = true;
      return value;
    });
    final bare = rendered.trim();
    if (hadKnown && !filled && bare.isNotEmpty && bare.endsWith(':')) continue;
    if (hadKnown && bare.isEmpty) {
      if (out.isNotEmpty && out.last.trimRight().endsWith(':')) {
        out.removeLast();
      }
      if (out.isNotEmpty && out.last.trim().isEmpty) out.removeLast();
      continue;
    }
    out.add(rendered);
  }
  return out.join('\n');
}

/// The values of one send. A fact that is not known is an empty string.
/// `{المدرس}` is always `TeacherCopy.titleWithName`.
/// `نوفمبر 2026 وديسمبر 2026`.
String monthsAr(List<String> months) => months.map(monthLabelAr).join(' و');

/// `ملزمة 60 ج.م، كتاب 100 ج.م`. Nothing when a part of them is paid already: they are not inside what remains then.
String _extrasAr(List<InvoiceExtra> extras, Money? remaining) {
  final sum = extras.fold(Money.zero, (s, x) => s + x.amount);
  if (remaining == null || sum.piastres > remaining.piastres) return '';
  return [for (final x in extras) '${x.title} ${egp(x.amount)}'].join('، ');
}

Map<String, String> templateValues({
  required StudentRow student,
  required TeacherCopy copy,
  String? groupName,
  List<ScheduleItem> schedule = const [],
  String? month,
  Money? amount,
  Money? remaining,
  List<InvoiceExtra> extras = const [],
  String? examName,
  String? score,
  MonthRecord? record,
  String? homework,
  String? concern,
}) => {
  kVarStudent: student.name,
  kVarGuardian: student.parentName ?? '',
  kVarGroup: groupName ?? '',
  kVarSchedule: scheduleSummary(schedule),
  kVarMonth: month == null ? '' : monthLabelAr(month),
  kVarAmount: amount == null ? '' : egp(amount),
  kVarRemaining: remaining == null ? '' : egp(remaining),
  kVarExtras: _extrasAr(extras, remaining),
  kVarPayTo: copy.payTo,
  kVarTeacher: copy.titleWithName,
  kVarExam: examName ?? '',
  kVarScore: score ?? '',
  kVarAttendance: record == null ? '' : attendanceWordsAr(record),
  kVarHomework: homework ?? (record == null ? '' : homeworkWordsAr(record)),
  kVarExams: record == null ? '' : examsWordsAr(record),
  kVarConcern: concern ?? '',
};

/// Shown when a message addressed to the parent has no usable guardian number.
const kGuardianPhoneMissingAr =
    'رقم ولي الأمر مش متسجّل أو غلط. عدّله من صفحة الطالب.';

/// Who a message goes to: [phone] is the canonical mobile as WhatsApp wants it
/// (`20` + the number without its leading 0).
class WaRecipient {
  const WaRecipient(this.phone, {required this.isGuardian});

  final String phone;
  final bool isGuardian;
}

/// Whether a template's text speaks to the parent. The seeded kinds (payment
/// reminder, absence notice, exam result) always do, whatever the teacher
/// edited them into; a custom template does when its text uses
/// `{اسم_ولي_الأمر}`. Fail-safe: only a custom text without that variable is
/// treated as not parent-addressed.
bool isParentAddressed(TemplateKind kind, String body) =>
    kind != TemplateKind.custom || body.contains(kVarGuardian);

/// The guardian's number through the canonical Egyptian normaliser.
///
/// - A valid guardian number always wins.
/// - A guardian number that is present but invalid gives null; it is never
///   rerouted to the student.
/// - Only a blank guardian number may fall back to the student's own number,
///   and never for a [parentAddressed] text.
WaRecipient? whatsAppRecipient(
  StudentRow student, {
  bool parentAddressed = true,
}) {
  final raw = student.parentPhone;
  final parent = canonicalPhone(raw);
  if (parent != null) {
    return WaRecipient('20${parent.substring(1)}', isGuardian: true);
  }
  if (raw != null && raw.trim().isNotEmpty) return null;
  if (parentAddressed) return null;
  final own = canonicalPhone(student.phone);
  if (own != null) {
    return WaRecipient('20${own.substring(1)}', isGuardian: false);
  }
  return null;
}

/// `https://wa.me/<phone>?text=...`, or null without a valid [recipient]
/// (never a link to the contact picker).
Uri? whatsAppUri(WaRecipient? recipient, String text) => recipient == null
    ? null
    : Uri.parse(
        'https://wa.me/${recipient.phone}?text=${Uri.encodeComponent(text)}',
      );
