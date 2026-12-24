import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../data/repos/question_bank_repository.dart';
import '../../data/repos/students_repository.dart' show normalizeArabic;
import 'question_bank_routes.dart';
import 'question_labels.dart';

/// The questions of one lesson ([lessonId]) or of the whole bank: search by text,
/// filter by type, open to edit, delete with a confirmation. Needs `create_exams`
/// (fails closed).
class QuestionBankPage extends StatefulWidget {
  const QuestionBankPage({super.key, required this.bank, this.lessonId});

  final QuestionBankAccess bank;
  final String? lessonId;

  @override
  State<QuestionBankPage> createState() => _QuestionBankPageState();
}

class _QuestionBankPageState extends State<QuestionBankPage> {
  final _search = TextEditingController();
  String _query = '';
  String? _type;
  String? _lessonName;

  @override
  void initState() {
    super.initState();
    _loadLessonName();
  }

  Future<void> _loadLessonName() async {
    final id = widget.lessonId;
    if (id == null) return;
    try {
      final all = await widget.bank.watchLessons().first;
      final hit = all.where((e) => e.lesson.id == id);
      if (hit.isNotEmpty && mounted) {
        setState(() => _lessonName = hit.first.lesson.name);
      }
    } on Object {
      // The title stays generic.
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _delete(QuestionRow q) async {
    final ok = await showDialog<bool>(
      context: context,
      barrierColor: MdColors.of(context).scrim,
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        child: MdDialog(
          title: 'حذف السؤال؟',
          body:
              'السؤال هيتحذف من البنك. الامتحانات اللي استخدمته بتفضل زي ما هي.',
          actions: [
            MdButton(
              label: 'إلغاء',
              kind: MdButtonKind.ghost,
              onPressed: () => Navigator.of(dialogContext).pop(false),
            ),
            MdButton(
              key: const Key('confirmDelete'),
              label: 'حذف',
              kind: MdButtonKind.danger,
              onPressed: () => Navigator.of(dialogContext).pop(true),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await widget.bank.deleteQuestion(q.id);
    } on Object {
      if (mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(const SnackBar(content: Text('متحذفش. جرّب تاني.')));
      }
    }
  }

  bool _matches(QuestionRow q) {
    if (_type != null && q.type.wire != _type) return false;
    final needle = normalizeArabic(_query);
    if (needle.isEmpty) return true;
    final hay = normalizeArabic(
      [q.text ?? '', q.explanation ?? '', ...q.tags, ...?q.options].join(' '),
    );
    return hay.contains(needle);
  }

  @override
  Widget build(BuildContext context) {
    final lessonId = widget.lessonId;
    return Scaffold(
      appBar: MdAppBar(
        title: _lessonName ?? 'كل الأسئلة',
        section: MdSection.exam,
      ),
      body: PermissionGate(
        perm: kCreateExams,
        child: Stack(
          children: [
            Column(
              children: [
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(
                    MdSpace.s4,
                    MdSpace.s4,
                    MdSpace.s4,
                    MdSpace.s2,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      MdSearchField(
                        key: const Key('search'),
                        hint: 'كلمة من السؤال',
                        controller: _search,
                        onChanged: (v) => setState(() => _query = v),
                      ),
                      const SizedBox(height: MdSpace.s2),
                      Wrap(
                        spacing: MdSpace.s2,
                        children: [
                          ChoiceChip(
                            key: const Key('filter:all'),
                            label: const Text('الكل'),
                            selected: _type == null,
                            onSelected: (_) => setState(() => _type = null),
                          ),
                          for (final e in kQuestionTypeLabels.entries)
                            ChoiceChip(
                              key: Key('filter:${e.key}'),
                              label: Text(e.value),
                              selected: _type == e.key,
                              onSelected: (_) => setState(() => _type = e.key),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: StreamBuilder<List<QuestionEntry>>(
                    stream: widget.bank.watchQuestions(lessonId: lessonId),
                    builder: (context, snap) {
                      if (snap.hasError) {
                        return const Center(
                          child: MdEmptyState(
                            title: 'مقدرناش نحمّل الأسئلة',
                            body: 'جرّب تاني بعد شوية.',
                          ),
                        );
                      }
                      final all = snap.data;
                      if (all == null) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      final list = [
                        for (final e in all)
                          if (_matches(e.question)) e,
                      ];
                      if (list.isEmpty) {
                        return Center(
                          child: MdEmptyState(
                            title: all.isEmpty
                                ? 'لسه مفيش أسئلة'
                                : 'مفيش نتايج',
                            body: all.isEmpty ? 'ضيف أول سؤال.' : null,
                          ),
                        );
                      }
                      return ListView(
                        padding: const EdgeInsetsDirectional.fromSTEB(
                          MdSpace.s4,
                          MdSpace.s2,
                          MdSpace.s4,
                          MdSpace.s16 * 2,
                        ),
                        children: [
                          for (final e in list)
                            Padding(
                              padding: const EdgeInsetsDirectional.only(
                                bottom: MdSpace.s2,
                              ),
                              child: QuestionTile(
                                entry: e,
                                onTap: () => context.push(
                                  bankQuestionRoute(e.question.id),
                                ),
                                onDelete: () => _delete(e.question),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
            PositionedDirectional(
              end: MdSpace.s4,
              bottom: MdSpace.s4,
              child: FloatingActionButton.extended(
                key: const Key('addQuestion'),
                onPressed: () => context.push(
                  lessonId == null
                      ? kNewBankQuestionRoute
                      : newLessonQuestionRoute(lessonId),
                ),
                icon: const Icon(Icons.add),
                label: const Text('سؤال جديد'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One question row: text (or "image question"), type, difficulty, scope, pills.
class QuestionTile extends StatelessWidget {
  const QuestionTile({
    super.key,
    required this.entry,
    this.onTap,
    this.onDelete,
  });

  final QuestionEntry entry;
  final VoidCallback? onTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final q = entry.question;
    final title = (q.text?.trim().isNotEmpty ?? false)
        ? q.text!.trim()
        : (q.imageId != null ? 'سؤال بصورة' : 'سؤال');
    return MdListRow(
      key: Key('question:${q.id}'),
      title: title,
      written: true,
      subtitle: [
        questionTypeLabel(q.type),
        difficultyLabel(q.difficulty),
        scopeLabel(grade: q.gradeYear, stage: q.stage.wire, term: q.term?.wire),
      ].where((s) => s.isNotEmpty).join(' · '),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (entry.pending)
            const MdPill(label: 'لسه بيتزامن', tone: MdPillTone.caution),
          if (onDelete != null)
            IconButton(
              key: Key('deleteQuestion:${q.id}'),
              tooltip: 'حذف السؤال',
              icon: const Icon(Icons.delete_outline),
              onPressed: onDelete,
            ),
        ],
      ),
      onTap: onTap,
    );
  }
}
