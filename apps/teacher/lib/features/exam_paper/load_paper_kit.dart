import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../core/teacher_copy.dart';
import '../../data/repos/exam_files_repository.dart';
import '../../data/repos/exams_repository.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/profile_repository.dart';
import '../../data/repos/students_repository.dart';
import 'exam_paper_kit.dart';

/// Everything about one exam on paper, read from this phone. The question file is fetched when it is not here yet, which is
/// the only step that can need internet.
Future<ExamPaperKit> loadPaperKit({
  required String examId,
  required ExamsAccess exams,
  required ExamFilesAccess files,
  required StudentsAccess students,
  required ProfileAccess profile,
  GroupsAccess? groups,
}) async {
  final exam = (await exams.watchOne(examId).first)?.exam;
  if (exam == null) throw StateError('exam');
  ExamQuestionFile file;
  try {
    file = await files.readLocal(examId, ExamFileSet.questions);
  } on ExamFileMissing {
    file = await files.questions(examId);
  }
  final list = await students
      .watch(groupId: exam.groupId, status: StudentStatus.active)
      .first;
  final only = exam.participantStudentIds.toSet();
  final all = await groups?.watchAll().first ?? const <GroupEntry>[];
  final row = await profile
      .watch()
      .firstWhere((r) => r != null)
      .timeout(const Duration(seconds: 10));
  return ExamPaperKit(
    exam: exam,
    file: file,
    roster: [
      for (final s in list)
        if (only.isEmpty || only.contains(s.student.id)) s.student,
    ]..sort((a, b) => a.name.compareTo(b.name)),
    copy: TeacherCopy(row!),
    group: [
      for (final g in all)
        if (g.group.id == exam.groupId) g.group,
    ].firstOrNull,
  );
}

/// Shown when the exam's questions could not be read.
class PaperKitError extends StatelessWidget {
  const PaperKitError(this.error, {super.key, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: MdEmptyState(
      icon: Icons.cloud_off_rounded,
      section: MdSection.exam,
      title: 'مقدرناش نحمّل الأسئلة',
      body: examFilesErrorAr(error),
      action: MdButton(
        key: const Key('paperKitRetry'),
        label: 'جرّب تاني',
        onPressed: onRetry,
      ),
    ),
  );
}
