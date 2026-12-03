import 'package:mudarris_api/mudarris_api.dart';

import '../../core/teacher_copy.dart';
import '../money/money_labels.dart';

/// The variables a template may use, brace included.
const kVarStudent = '{اسم_الطالب}';
const kVarGuardian = '{اسم_ولي_الأمر}';
const kVarGroup = '{المجموعة}';
const kVarMonth = '{الشهر}';
const kVarAmount = '{المبلغ}';
const kVarRemaining = '{المتبقي}';
const kVarTeacher = '{المدرس}';

/// Exam-result sends also know the exam and the score.
const kVarExam = '{الامتحان}';
const kVarScore = '{الدرجة}';

const kTemplateVariables = <String>[
  kVarStudent,
  kVarGuardian,
  kVarGroup,
  kVarMonth,
  kVarAmount,
  kVarRemaining,
  kVarTeacher,
  kVarExam,
  kVarScore,
];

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
///   «الشهر:».
/// - A value is inserted as is; it is never scanned for variables again.
String renderTemplate(String template, Map<String, String?> values) {
  final out = <String>[];
  for (final line in template.split('\n')) {
    var hadKnown = false;
    final rendered = line.replaceAllMapped(_token, (m) {
      final token = m.group(0)!;
      if (!kTemplateVariables.contains(token)) return token;
      hadKnown = true;
      return values[token] ?? '';
    });
    if (hadKnown && rendered.trim().isEmpty) {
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
Map<String, String> templateValues({
  required StudentRow student,
  required TeacherCopy copy,
  String? groupName,
  String? month,
  Money? amount,
  Money? remaining,
  String? examName,
  String? score,
}) => {
  kVarStudent: student.name,
  kVarGuardian: student.parentName ?? '',
  kVarGroup: groupName ?? '',
  kVarMonth: month == null ? '' : monthLabelAr(month),
  kVarAmount: amount == null ? '' : egp(amount),
  kVarRemaining: remaining == null ? '' : egp(remaining),
  kVarTeacher: copy.titleWithName,
  kVarExam: examName ?? '',
  kVarScore: score ?? '',
};

/// Who a message goes to: [phone] is the canonical mobile as WhatsApp wants it
/// (`20` + the number without its leading 0).
class WaRecipient {
  const WaRecipient(this.phone, {required this.isGuardian});

  final String phone;
  final bool isGuardian;
}

/// The guardian's number, else the student's, each through the canonical
/// Egyptian normaliser; null when neither is valid.
WaRecipient? whatsAppRecipient(StudentRow student) {
  final parent = canonicalPhone(student.parentPhone);
  if (parent != null) {
    return WaRecipient('20${parent.substring(1)}', isGuardian: true);
  }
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
