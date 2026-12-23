import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

String examStatusLabel(ExamStatus s) => switch (s) {
  ExamStatus.draft => 'مسودة',
  ExamStatus.ready => 'جاهز',
  ExamStatus.running => 'جارٍ',
  ExamStatus.paused => 'متوقف مؤقتًا',
  ExamStatus.finished => 'منتهٍ',
  ExamStatus.deleted => 'محذوف',
  ExamStatus.unknown => '—',
};

/// The state of [e] in words. Marks by hand are being written or shown; they are never "ready" or "running".
String examStateLabel(ExamRow e) => !e.marksOnly
    ? examStatusLabel(e.status)
    : e.status == ExamStatus.finished
    ? 'النتيجة ظهرت'
    : 'رصد الدرجات';

MdPillTone examStatusTone(ExamStatus s) => switch (s) {
  ExamStatus.running => MdPillTone.ok,
  ExamStatus.paused => MdPillTone.warn,
  ExamStatus.ready => MdPillTone.caution,
  ExamStatus.finished => MdPillTone.neutral,
  _ => MdPillTone.neutral,
};

String examKindLabel(ExamKind k) => k == ExamKind.paper ? 'ورقي' : 'أونلاين';

/// The button label of the move [from] -> [to].
String transitionLabel(ExamStatus from, ExamStatus to) => switch (to) {
  ExamStatus.draft => 'إرجاع إلى مسودة',
  ExamStatus.ready => 'تجهيز الامتحان',
  ExamStatus.running =>
    from == ExamStatus.ready ? 'بدء الامتحان' : 'استئناف الامتحان',
  ExamStatus.paused => 'إيقاف مؤقت',
  ExamStatus.finished => 'إنهاء الامتحان',
  _ => to.wire,
};
