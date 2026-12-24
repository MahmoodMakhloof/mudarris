import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/permission_gate.dart';
import '../../data/repos/exam_files_repository.dart';
import '../../data/repos/exam_results_repository.dart';
import '../../data/repos/exams_repository.dart';
import '../../data/repos/students_repository.dart';
import '../auth/auth_cubit.dart';
import 'essay_scope.dart';
import 'exam_routes.dart';
import 'result_labels.dart';

/// Essay grading: pick one of the essay questions you work on, then grade each
/// student's answer (marks up to the question's marks and an optional note). Needs
/// `grade_exams` (fail closed). A grader sees only the questions assigned to them
/// (`essaysFor`); the essays file is verified by `ExamFilesRepository`.
class EssayGradingPage extends StatefulWidget {
  const EssayGradingPage({
    super.key,
    required this.exams,
    required this.results,
    required this.files,
    required this.examId,
    this.students,
  });

  final ExamsAccess exams;
  final ExamResultsAccess results;
  final ExamFilesAccess files;
  final String examId;
  final StudentsAccess? students;

  @override
  State<EssayGradingPage> createState() => _EssayGradingPageState();
}

class _EssayGradingPageState extends State<EssayGradingPage> {
  late Future<ExamQuestionFile> _essays = widget.files.essays(widget.examId);
  String? _selected;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const MdAppBar(title: 'تصحيح المقالي', section: MdSection.exam),
      body: PermissionGate(
        perm: kGradeExams,
        // A Builder: the file is requested only once the gate lets the page in.
        child: Builder(
          builder: (context) => FutureBuilder<ExamQuestionFile>(
            future: _essays,
            builder: (context, snap) {
              if (snap.hasError) {
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      MdEmptyState(
                        title: 'مقدرناش نفتح الأسئلة المقالية',
                        body: examFilesErrorAr(snap.error!),
                      ),
                      MdButton(
                        key: const Key('retryEssays'),
                        label: 'إعادة',
                        kind: MdButtonKind.ghost,
                        onPressed: () => setState(() {
                          _essays = widget.files.essays(widget.examId);
                        }),
                      ),
                    ],
                  ),
                );
              }
              final file = snap.data;
              if (file == null) {
                return const Center(child: CircularProgressIndicator());
              }
              return StreamBuilder<ExamEntry?>(
                stream: widget.exams.watchOne(widget.examId),
                builder: (context, ex) {
                  final exam = ex.data?.exam;
                  if (exam == null) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  return _scoped(context, file, exam);
                },
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _scoped(BuildContext context, ExamQuestionFile file, ExamRow exam) {
    final claims = claimsOf(context.watch<AuthCubit>().state);
    final perms = claims == null ? null : PermissionSet.fromClaims(claims);
    final mine = essaysFor(
      essays: file.questions,
      graders: exam.essayGraders,
      userId: claims?.userId ?? '',
      seesAll:
          perms != null &&
          (perms.has(kRunExams) || perms.has(kCreateExamsPerm)),
    );
    final c = MdColors.of(context);
    if (mine.isEmpty) {
      return const Center(
        child: MdEmptyState(
          key: Key('noEssays'),
          title: 'مفيش أسئلة مقالية ليك',
          body: 'مفيش أسئلة مقالية متسندة ليك في الامتحان ده.',
        ),
      );
    }
    final q = mine.firstWhere(
      (e) => e.id == _selected,
      orElse: () => mine.first,
    );
    return ListView(
      padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s6),
      children: [
        MdBand(
          section: MdSection.exam,
          overlap: MdCard(
            raised: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MdReadText(
                  q.text ?? 'سؤال ${q.position}',
                  style: MdType.titleM.copyWith(color: c.text),
                ),
                const SizedBox(height: MdSpace.s1),
                Text(
                  'الدرجة: ${markText(q.marks)}',
                  key: const Key('questionMarks'),
                  style: MdType.bodyS.copyWith(color: c.textMuted),
                ),
              ],
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                exam.title,
                style: MdType.displayL.copyWith(color: MdSection.exam.on),
              ),
              const SizedBox(height: MdSpace.s3),
              Wrap(
                spacing: MdSpace.s2,
                runSpacing: MdSpace.s2,
                children: [
                  for (final e in mine)
                    MdChip(
                      key: Key('essayQ:${e.id}'),
                      label: 'سؤال ${e.position}',
                      selected: e.id == q.id,
                      onTap: () => setState(() => _selected = e.id),
                    ),
                ],
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 14, 16, 0),
          child: _Answers(
            key: ValueKey(q.id),
            question: q,
            examId: widget.examId,
            results: widget.results,
            files: widget.files,
            students: widget.students,
          ),
        ),
      ],
    );
  }
}

class _Answers extends StatefulWidget {
  const _Answers({
    super.key,
    required this.question,
    required this.examId,
    required this.results,
    required this.files,
    required this.students,
  });

  final ExamFileQuestion question;
  final String examId;
  final ExamResultsAccess results;
  final ExamFilesAccess files;
  final StudentsAccess? students;

  @override
  State<_Answers> createState() => _AnswersState();
}

class _AnswersState extends State<_Answers> {
  Future<Map<String, String>>? _photos;
  Set<String> _photoKey = {};

  /// One URL fetch per set of photo ids (the signed URLs live minutes).
  Future<Map<String, String>> _urls(List<ResultEntry> rows) {
    final refs = <AnswerPhotoRef>[];
    for (final e in rows) {
      for (final a in e.row.answers) {
        if (a.questionId != widget.question.id) continue;
        for (final p in a.photoIds) {
          refs.add(AnswerPhotoRef(studentId: e.row.studentId, photoId: p));
        }
      }
    }
    final key = {for (final r in refs) r.photoId};
    if (_photos == null || !_setEquals(key, _photoKey)) {
      _photoKey = key;
      _photos = refs.isEmpty
          ? Future.value(const {})
          : widget.files
                .answerPhotoUrls(widget.examId, refs)
                .catchError((Object _) => <String, String>{});
    }
    return _photos!;
  }

  bool _setEquals(Set<String> a, Set<String> b) =>
      a.length == b.length && a.containsAll(b);

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<StudentEntry>>(
      stream: widget.students?.watch(),
      builder: (context, stu) {
        final names = studentNames(stu.data ?? const []);
        return StreamBuilder<List<ResultEntry>>(
          stream: widget.results.watchForExam(widget.examId),
          builder: (context, snap) {
            final rows = snap.data;
            if (rows == null) {
              return const Center(child: CircularProgressIndicator());
            }
            final mine =
                [
                  for (final e in rows)
                    if (e.row.answers.any(
                      (a) => a.questionId == widget.question.id,
                    ))
                      e,
                ]..sort(
                  (a, b) => (names[a.row.studentId] ?? '').compareTo(
                    names[b.row.studentId] ?? '',
                  ),
                );
            if (mine.isEmpty) {
              return const MdEmptyState(
                title: 'لسه مفيش إجابات',
                body: 'هتظهر هنا إجابات الطلاب على السؤال ده.',
              );
            }
            return FutureBuilder<Map<String, String>>(
              future: _urls(mine),
              builder: (context, photos) => Column(
                children: [
                  for (final e in mine)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(
                        bottom: MdSpace.s3,
                      ),
                      child: _GradeCard(
                        key: Key('grade:${e.row.studentId}'),
                        name: names[e.row.studentId] ?? kUnknownStudentAr,
                        entry: e,
                        question: widget.question,
                        examId: widget.examId,
                        results: widget.results,
                        photoUrls: photos.data ?? const {},
                      ),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _GradeCard extends StatefulWidget {
  const _GradeCard({
    super.key,
    required this.name,
    required this.entry,
    required this.question,
    required this.examId,
    required this.results,
    required this.photoUrls,
  });

  final String name;
  final ResultEntry entry;
  final ExamFileQuestion question;
  final String examId;
  final ExamResultsAccess results;
  final Map<String, String> photoUrls;

  @override
  State<_GradeCard> createState() => _GradeCardState();
}

class _GradeCardState extends State<_GradeCard> {
  late final NormalizingController _marks = NormalizingController.money(
    text: _answer.awardedMarks == null
        ? null
        : markText(_answer.awardedMarks!),
  );
  late final TextEditingController _note = TextEditingController(
    text: _answer.feedback,
  );
  bool _busy = false;
  String? _error;

  ResultAnswer get _answer => widget.entry.row.answers.firstWhere(
    (a) => a.questionId == widget.question.id,
  );

  @override
  void dispose() {
    _marks.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.results.gradeEssay(
        examId: widget.examId,
        studentId: widget.entry.row.studentId,
        questionId: widget.question.id,
        marksText: _marks.text,
        questionMarks: widget.question.marks,
        feedback: _note.text,
      );
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(const SnackBar(content: Text('اتحفظت الدرجة.')));
    } on ExamResultInputError catch (e) {
      if (mounted) setState(() => _error = e.messageAr);
    } on Object {
      if (mounted) setState(() => _error = kGenericErrorAr);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final a = _answer;
    return MdCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.name,
                  style: MdType.titleM.copyWith(color: c.text),
                ),
              ),
              if (a.awardedMarks != null)
                MdPill(
                  key: const Key('gradedPill'),
                  label: 'اتصحح ${markText(a.awardedMarks!)}',
                  tone: MdPillTone.ok,
                ),
              if (widget.entry.pending)
                const Padding(
                  padding: EdgeInsetsDirectional.only(start: MdSpace.s1),
                  child: MdPill(
                    label: 'لسه بيتزامن',
                    tone: MdPillTone.caution,
                  ),
                ),
            ],
          ),
          const SizedBox(height: MdSpace.s2),
          MdReadText(
            (a.textAnswer == null || a.textAnswer!.isEmpty)
                ? (a.photoIds.isEmpty ? 'مجاوبش' : 'إجابة بالصور')
                : a.textAnswer!,
            style: MdType.body.copyWith(color: c.text),
          ),
          if (a.photoIds.isNotEmpty) ...[
            const SizedBox(height: MdSpace.s2),
            Wrap(
              spacing: MdSpace.s2,
              runSpacing: MdSpace.s2,
              children: [
                for (final id in a.photoIds) _Photo(url: widget.photoUrls[id]),
              ],
            ),
          ],
          const SizedBox(height: MdSpace.s3),
          MdTextField(
            key: const Key('marksField'),
            label: 'الدرجة (من ${markText(widget.question.marks)})',
            controller: _marks,
            keyboardType: _marks.keyboardType,
            textDirection: TextDirection.ltr,
            error: _error,
          ),
          const SizedBox(height: MdSpace.s2),
          MdTextField(
            key: const Key('noteField'),
            label: 'ملاحظة للطالب (اختياري)',
            controller: _note,
            maxLines: 2,
          ),
          const SizedBox(height: MdSpace.s3),
          MdButton(
            key: const Key('saveGrade'),
            label: 'حفظ الدرجة',
            expand: true,
            onPressed: _busy ? null : _save,
          ),
        ],
      ),
    );
  }
}

class _Photo extends StatelessWidget {
  const _Photo({required this.url});

  final String? url;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    Widget box(Widget child) => SizedBox(
      width: 96,
      height: 96,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: c.surface,
          border: Border.all(color: c.hairline),
          borderRadius: BorderRadius.circular(MdRadius.md),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(MdRadius.md),
          child: child,
        ),
      ),
    );
    final u = url;
    if (u == null) {
      return box(const Icon(Icons.image_not_supported_outlined));
    }
    return box(
      Image.network(
        u,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined),
      ),
    );
  }
}
