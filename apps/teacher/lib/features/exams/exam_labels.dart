import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

String examStatusLabel(ExamStatus s) => switch (s) {
  ExamStatus.draft => 'مسودة',
  ExamStatus.ready => 'جاهز',
  ExamStatus.running => 'شغّال',
  ExamStatus.paused => 'متوقف مؤقتًا',
  ExamStatus.finished => 'خلص',
  ExamStatus.deleted => 'محذوف',
  ExamStatus.unknown => '—',
};

/// The state of [e] in words. Marks by hand are being written or shown, they are never "ready" or "running"; and nothing
/// runs when the exam is on paper.
String examStateLabel(ExamRow e) {
  if (e.kind != ExamKind.paper) return examStatusLabel(e.status);
  if (e.status == ExamStatus.finished) return 'النتيجة ظهرت';
  if (e.marksOnly) return 'رصد الدرجات';
  return e.status == ExamStatus.running || e.status == ExamStatus.paused
      ? 'بيتصحّح'
      : examStatusLabel(e.status);
}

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
  ExamStatus.draft => 'رجّعه مسودة',
  ExamStatus.ready => 'تجهيز الامتحان',
  ExamStatus.running =>
    from == ExamStatus.ready ? 'بدء الامتحان' : 'استئناف الامتحان',
  ExamStatus.paused => 'إيقاف مؤقت',
  ExamStatus.finished => 'إنهاء الامتحان',
  _ => to.wire,
};
