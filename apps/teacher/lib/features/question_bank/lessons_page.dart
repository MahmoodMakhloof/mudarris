import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../core/egypt_defaults.dart';
import '../../data/repos/profile_repository.dart';
import '../../data/repos/question_bank_repository.dart';
import 'question_bank_routes.dart';
import 'question_labels.dart';

/// بنك الأسئلة: the lessons, each opening its questions, and a shortcut to every
/// question. Needs `create_exams` (fails closed).
class LessonsPage extends StatefulWidget {
  const LessonsPage({super.key, required this.bank, this.profile});

  final QuestionBankAccess bank;

  /// Supplies the default subject of a new lesson.
  final ProfileAccess? profile;

  @override
  State<LessonsPage> createState() => _LessonsPageState();
}

class _LessonsPageState extends State<LessonsPage> {
  Future<String> _defaultSubject() async {
    try {
      final row = await widget.profile?.watch().first;
      final s = row?.subjects ?? const <String>[];
      return s.isEmpty ? '' : s.first;
    } on Object {
      return '';
    }
  }

  Future<void> _failed() async {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(content: Text('تعذّر الحفظ. حاول مرة أخرى.')),
    );
  }

  Future<void> _add() async {
    final subject = await _defaultSubject();
    if (!mounted) return;
    final result = await showDialog<LessonDraft>(
      context: context,
      barrierColor: MdColors.of(context).scrim,
      builder: (_) => LessonDialog(defaultSubject: subject),
    );
    if (result == null) return;
    try {
      await widget.bank.createLesson(result);
    } on Object {
      await _failed();
    }
  }

  Future<void> _edit(LessonRow lesson) async {
    final result = await showDialog<LessonDraft>(
      context: context,
      barrierColor: MdColors.of(context).scrim,
      builder: (_) => LessonDialog(lesson: lesson),
    );
    if (result == null) return;
    final fields = <String, dynamic>{
      if (result.name != lesson.name) 'name': result.name,
      if (result.subject != lesson.subject) 'subject': result.subject,
      if (result.stage != lesson.stage.wire) 'stage': result.stage,
      if (result.gradeYear != lesson.gradeYear) 'gradeYear': result.gradeYear,
      if (result.term != lesson.term?.wire) 'term': result.term,
    };
    if (fields.isEmpty) return;
    try {
      await widget.bank.patchLesson(lesson.id, fields);
    } on Object {
      await _failed();
    }
  }

  Future<void> _delete(LessonRow lesson) async {
    final ok = await showDialog<bool>(
      context: context,
      barrierColor: MdColors.of(context).scrim,
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        child: MdDialog(
          title: 'حذف الدرس؟',
          body:
              'سيُحذف «${lesson.name}» ويبقى ما فيه من أسئلة في البنك بدون درس.',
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
    if (ok != true) return;
    try {
      await widget.bank.deleteLesson(lesson.id);
    } on Object {
      await _failed();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('بنك الأسئلة')),
      body: PermissionGate(
        perm: kCreateExams,
        child: Stack(
          children: [
            StreamBuilder<List<LessonEntry>>(
              stream: widget.bank.watchLessons(),
              builder: (context, snap) {
                if (snap.hasError) {
                  return const Center(
                    child: MdEmptyState(
                      title: 'تعذّر تحميل الدروس',
                      body: 'حاول مرة أخرى بعد قليل.',
                    ),
                  );
                }
                final list = snap.data;
                if (list == null) {
                  return const Center(child: CircularProgressIndicator());
                }
                return ListView(
                  padding: const EdgeInsetsDirectional.fromSTEB(
                    MdSpace.s4,
                    MdSpace.s4,
                    MdSpace.s4,
                    MdSpace.s16 * 2,
                  ),
                  children: [
                    Padding(
                      padding: const EdgeInsetsDirectional.only(
                        bottom: MdSpace.s2,
                      ),
                      child: MdListRow(
                        key: const Key('allQuestions'),
                        title: 'كل الأسئلة',
                        leading: Icon(
                          Icons.quiz_outlined,
                          color: MdColors.of(context).textMuted,
                        ),
                        onTap: () => context.push(kBankQuestionsRoute),
                      ),
                    ),
                    if (list.isEmpty)
                      const MdEmptyState(
                        title: 'لا توجد دروس بعد',
                        body: 'أضف درسًا ثم ضع أسئلته فيه.',
                      ),
                    for (final e in list)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(
                          bottom: MdSpace.s2,
                        ),
                        child: _LessonTile(
                          entry: e,
                          onOpen: () =>
                              context.push(bankLessonRoute(e.lesson.id)),
                          onEdit: () => _edit(e.lesson),
                          onDelete: () => _delete(e.lesson),
                        ),
                      ),
                  ],
                );
              },
            ),
            PositionedDirectional(
              end: MdSpace.s4,
              bottom: MdSpace.s4,
              child: FloatingActionButton.extended(
                key: const Key('addLesson'),
                onPressed: _add,
                icon: const Icon(Icons.add),
                label: const Text('درس جديد'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LessonTile extends StatelessWidget {
  const _LessonTile({
    required this.entry,
    required this.onOpen,
    required this.onEdit,
    required this.onDelete,
  });

  final LessonEntry entry;
  final VoidCallback onOpen;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final l = entry.lesson;
    return MdListRow(
      key: Key('lesson:${l.id}'),
      title: l.name,
      subtitle: [
        l.subject,
        scopeLabel(grade: l.gradeYear, stage: l.stage.wire, term: l.term?.wire),
      ].where((s) => s.isNotEmpty).join(' · '),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (entry.pending)
            const MdPill(label: 'قيد المزامنة', tone: MdPillTone.caution),
          IconButton(
            key: Key('editLesson:${l.id}'),
            tooltip: 'تعديل الدرس',
            icon: const Icon(Icons.edit_outlined),
            onPressed: onEdit,
          ),
          IconButton(
            key: Key('deleteLesson:${l.id}'),
            tooltip: 'حذف الدرس',
            icon: const Icon(Icons.delete_outline),
            onPressed: onDelete,
          ),
        ],
      ),
      onTap: onOpen,
    );
  }
}

/// The lesson form: name, subject, stage, optional grade and term. Pops its own
/// route with a [LessonDraft] (the dialog is on the root navigator, so the pop
/// uses this widget's own context).
class LessonDialog extends StatefulWidget {
  const LessonDialog({super.key, this.lesson, this.defaultSubject = ''});

  final LessonRow? lesson;
  final String defaultSubject;

  @override
  State<LessonDialog> createState() => _LessonDialogState();
}

class _LessonDialogState extends State<LessonDialog> {
  late final _name = TextEditingController(text: widget.lesson?.name ?? '');
  late final _subject = TextEditingController(
    text: widget.lesson?.subject ?? widget.defaultSubject,
  );
  late String? _stage = widget.lesson?.stage.wire;
  late String? _grade = widget.lesson?.gradeYear;
  late String? _term = widget.lesson?.term?.wire;
  final _errors = <String, String>{};

  @override
  void dispose() {
    _name.dispose();
    _subject.dispose();
    super.dispose();
  }

  void _save() {
    _errors.clear();
    final name = _name.text.trim();
    final subject = _subject.text.trim();
    if (name.isEmpty) _errors['name'] = 'اكتب اسم الدرس';
    if (name.length > 200) _errors['name'] = 'الاسم طويل جدًا';
    if (subject.isEmpty) _errors['subject'] = 'اكتب المادة';
    if (subject.length > 100) _errors['subject'] = 'اسم المادة طويل جدًا';
    if (_stage == null) _errors['stage'] = 'اختر المرحلة';
    if (_errors.isNotEmpty) {
      setState(() {});
      return;
    }
    Navigator.of(context).pop(
      LessonDraft(
        subject: subject,
        stage: _stage!,
        name: name,
        gradeYear: _grade != null && _grade!.endsWith('_$_stage')
            ? _grade
            : null,
        term: _term,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final grades = {
      for (final e in EgyptDefaults.grades.entries)
        if (_stage != null && e.key.endsWith('_$_stage')) e.key: e.value,
    };
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(MdSpace.s6),
      child: Material(
        color: c.surfaceRaised,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MdRadius.xl),
          side: BorderSide(color: c.hairline),
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsetsDirectional.all(MdSpace.s6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.lesson == null ? 'درس جديد' : 'تعديل الدرس',
                style: MdType.titleM.copyWith(color: c.text),
              ),
              const SizedBox(height: MdSpace.s4),
              MdTextField(
                key: const Key('lessonName'),
                label: 'اسم الدرس',
                controller: _name,
                error: _errors['name'],
                maxLength: 200,
              ),
              const SizedBox(height: MdSpace.s3),
              MdTextField(
                key: const Key('lessonSubject'),
                label: 'المادة',
                controller: _subject,
                error: _errors['subject'],
                maxLength: 100,
              ),
              const SizedBox(height: MdSpace.s3),
              Wrap(
                spacing: MdSpace.s2,
                children: [
                  for (final e in kStageLabels.entries)
                    ChoiceChip(
                      label: Text(e.value),
                      selected: _stage == e.key,
                      onSelected: (_) => setState(() {
                        _stage = e.key;
                        if (_grade != null && !_grade!.endsWith('_${e.key}')) {
                          _grade = null;
                        }
                      }),
                    ),
                ],
              ),
              if (_errors['stage'] != null)
                Padding(
                  padding: const EdgeInsetsDirectional.only(top: MdSpace.s1),
                  child: Text(
                    _errors['stage']!,
                    style: MdType.caption.copyWith(color: c.warn),
                  ),
                ),
              if (grades.isNotEmpty) ...[
                const SizedBox(height: MdSpace.s3),
                Wrap(
                  spacing: MdSpace.s2,
                  runSpacing: MdSpace.s2,
                  children: [
                    for (final e in grades.entries)
                      ChoiceChip(
                        label: Text(e.value),
                        selected: _grade == e.key,
                        onSelected: (on) =>
                            setState(() => _grade = on ? e.key : null),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: MdSpace.s3),
              Wrap(
                spacing: MdSpace.s2,
                children: [
                  for (final e in EgyptDefaults.terms.entries)
                    ChoiceChip(
                      label: Text(e.value),
                      selected: _term == e.key,
                      onSelected: (on) =>
                          setState(() => _term = on ? e.key : null),
                    ),
                ],
              ),
              const SizedBox(height: MdSpace.s6),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  MdButton(
                    label: 'إلغاء',
                    kind: MdButtonKind.ghost,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: MdSpace.s2),
                  MdButton(
                    key: const Key('saveLesson'),
                    label: 'حفظ',
                    onPressed: _save,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
