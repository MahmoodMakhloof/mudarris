import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../core/dates.dart';
import '../../core/labels.dart';
import '../../core/marks_text.dart';

/// The percent chip tone by band (tokens only).
MdPillTone percentTone(num p) => p >= 85
    ? MdPillTone.ok
    : p >= 60
    ? MdPillTone.caution
    : MdPillTone.warn;

/// What replaces the score when there is none. Arabic only: a status this build
/// does not know is `غير معروف`, never the server's wire text.
String examStatusText(ExamSummary e) => switch (e.status) {
  FamilyExamResultStatus.essayPending => examPending,
  FamilyExamResultStatus.absent => examAbsent,
  FamilyExamResultStatus.graded => examGraded,
  FamilyExamResultStatus.unknown => genericUnknown,
};

class ExamRow extends StatelessWidget {
  const ExamRow(this.exam, {super.key, required this.onTap});
  final ExamSummary exam;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final sub = [
      if (exam.subject != null && exam.subject!.isNotEmpty) exam.subject!,
      if (exam.examDate != null) fullDate(exam.examDate!),
    ].join(' · ');
    return Padding(
      padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
      child: MdCard(
        onTap: onTap,
        padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 14, 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    exam.title,
                    style: MdType.titleM.copyWith(color: c.text),
                  ),
                  if (sub.isNotEmpty)
                    Text(
                      sub,
                      style: MdType.caption.copyWith(color: c.textMuted),
                    ),
                ],
              ),
            ),
            const SizedBox(width: MdSpace.s3),
            if (exam.score != null && exam.totalMarks != null)
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  MarksText(
                    exam.score!,
                    exam.totalMarks!,
                    style: MdType.titleL.copyWith(
                      color: c.text,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  if (exam.percent != null)
                    MdPill(
                      label: '${percentLabel(exam.percent!)}%',
                      tone: percentTone(exam.percent!),
                    ),
                ],
              )
            else
              MdPill(label: examStatusText(exam)),
          ],
        ),
      ),
    );
  }
}
