import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../core/egypt_defaults.dart';
import '../../data/repos/exams_repository.dart';
import '../../data/repos/groups_repository.dart';
import '../exam_server/data/exam_prep_service.dart';
import '../exam_server/presentation/exam_server_bloc.dart';
import '../exam_server/presentation/prep_card.dart';
import 'exam_labels.dart';
import 'exam_routes.dart';

/// One exam: its summary and the status menu (only the moves the server allows).
/// Seeing it needs `view_exams`; moving the status needs `run_exams`; editing,
/// choosing the questions and deleting need `create_exams` (all fail closed).
class ExamControlPage extends StatefulWidget {
  const ExamControlPage({
    super.key,
    required this.exams,
    required this.examId,
    this.groups,
    this.prep,
    this.lan,
  });

  final ExamsAccess exams;
  final String examId;
  final GroupsAccess? groups;

  /// LAN exam prep and control; without them the LAN card is not shown (no
  /// network layer).
  final ExamPrepService? prep;
  final ExamServerCubit? lan;

  @override
  State<ExamControlPage> createState() => _ExamControlPageState();
}

class _ExamControlPageState extends State<ExamControlPage> {
  bool _busy = false;

  Future<void> _failed(String message) async {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<bool> _confirm({
    required String title,
    required String body,
    required String action,
    required Key actionKey,
    bool danger = false,
  }) async {
    final ok = await showDialog<bool>(
      context: context,
      barrierColor: MdColors.of(context).scrim,
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        child: MdDialog(
          title: title,
          body: body,
          actions: [
            MdButton(
              label: 'إلغاء',
              kind: MdButtonKind.ghost,
              onPressed: () => Navigator.of(dialogContext).pop(false),
            ),
            MdButton(
              key: actionKey,
              label: action,
              kind: danger ? MdButtonKind.danger : MdButtonKind.primary,
              onPressed: () => Navigator.of(dialogContext).pop(true),
            ),
          ],
        ),
      ),
    );
    return ok ?? false;
  }

  Future<void> _move(ExamRow exam, ExamStatus to) async {
    if (to == ExamStatus.finished) {
      final ok = await _confirm(
        title: 'إنهاء الامتحان؟',
        body:
            'ستظهر النتائج لأولياء الأمور بعد الإنهاء، ولن يستطيع الطلاب الدخول.',
        action: 'إنهاء',
        actionKey: const Key('confirmFinish'),
      );
      if (!ok) return;
    }
    setState(() => _busy = true);
    try {
      await widget.exams.setStatus(exam.id, to);
    } on Object {
      await _failed('تعذّر تغيير الحالة. حاول مرة أخرى.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(ExamRow exam) async {
    final ok = await _confirm(
      title: 'حذف الامتحان؟',
      body: 'سيُحذف «${exam.title}» وتبقى نتائج الطلاب محفوظة.',
      action: 'حذف',
      actionKey: const Key('confirmDelete'),
      danger: true,
    );
    if (!ok) return;
    try {
      await widget.exams.delete(exam.id);
      if (mounted && context.canPop()) context.pop();
    } on Object {
      await _failed('تعذّر الحذف. حاول مرة أخرى.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('الامتحان')),
      body: PermissionGate(
        perm: kViewExams,
        child: StreamBuilder<ExamEntry?>(
          stream: widget.exams.watchOne(widget.examId),
          builder: (context, snap) {
            if (snap.hasError) {
              return const Center(
                child: MdEmptyState(
                  title: 'تعذّر تحميل الامتحان',
                  body: 'حاول مرة أخرى بعد قليل.',
                ),
              );
            }
            if (!snap.hasData && snap.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            final entry = snap.data;
            if (entry == null) {
              return const Center(
                child: MdEmptyState(title: 'الامتحان غير موجود'),
              );
            }
            return _body(context, entry);
          },
        ),
      ),
    );
  }

  void _openLive(String id) {
    if (GoRouter.maybeOf(context) == null) return;
    context.push<void>(examLiveRoute(id));
  }

  /// The LAN card of an online exam that can run (ready, running or paused), or
  /// the way back into the live control when its server is already up.
  Widget _lanSection(ExamRow e, ExamPrepService prep, ExamServerCubit lan) {
    final canLan =
        e.kind == ExamKind.online &&
        (e.status == ExamStatus.ready ||
            e.status == ExamStatus.running ||
            e.status == ExamStatus.paused);
    if (!canLan) return const SizedBox.shrink();
    return BlocBuilder<ExamServerCubit, ExamServerState>(
      bloc: lan,
      builder: (context, state) => Padding(
        padding: const EdgeInsetsDirectional.only(top: MdSpace.s6),
        child: state.live && state.examId == e.id
            ? MdButton(
                key: const Key('openLive'),
                label: 'متابعة الامتحان المباشر',
                expand: true,
                onPressed: () => _openLive(e.id),
              )
            : PrepCard(
                examId: e.id,
                prep: prep,
                lan: lan,
                onStarted: () => _openLive(e.id),
              ),
      ),
    );
  }

  /// The status buttons. While the LAN server is live for this exam they are disabled:
  /// a generic "finish" would leave the server running and refuse the students' last
  /// answers, and pause/resume would drift from the server's own clock (B-I1). The
  /// live page owns those moves.
  Widget _statusMoves(ExamRow e, List<ExamStatus> moves) {
    Widget column(bool liveHere) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (liveHere)
          Padding(
            padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
            child: Text(
              'الامتحان شغّال على الشبكة. إنهاؤه وإيقافه من صفحة المتابعة المباشرة.',
              key: const Key('liveStatusHint'),
              style: MdType.bodyS.copyWith(color: MdColors.of(context).warn),
            ),
          ),
        for (final to in moves)
          Padding(
            padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
            child: MdButton(
              key: Key('status:${to.wire}'),
              label: transitionLabel(e.status, to),
              kind: to == ExamStatus.running
                  ? MdButtonKind.primary
                  : MdButtonKind.secondary,
              expand: true,
              onPressed: _busy || liveHere ? null : () => _move(e, to),
            ),
          ),
      ],
    );
    final lan = widget.lan;
    if (lan == null) return column(false);
    return BlocBuilder<ExamServerCubit, ExamServerState>(
      bloc: lan,
      builder: (context, state) => column(state.live && state.examId == e.id),
    );
  }

  Widget _body(BuildContext context, ExamEntry entry) {
    final e = entry.exam;
    final c = MdColors.of(context);
    final canRun = context.can(kRunExams);
    final canAuthor = context.can(kCreateExamsPerm);
    final moves = allowedTransitions(e.status, e.kind);
    return ListView(
      padding: const EdgeInsetsDirectional.all(MdSpace.s4),
      children: [
        Text(e.title, style: MdType.titleL.copyWith(color: c.text)),
        const SizedBox(height: MdSpace.s2),
        Wrap(
          spacing: MdSpace.s1,
          runSpacing: MdSpace.s1,
          children: [
            MdPill(
              label: examStatusLabel(e.status),
              tone: examStatusTone(e.status),
            ),
            MdPill(label: examKindLabel(e.kind)),
            if (entry.pending)
              const MdPill(label: 'قيد المزامنة', tone: MdPillTone.caution),
          ],
        ),
        const SizedBox(height: MdSpace.s3),
        _GroupLine(groupId: e.groupId, groups: widget.groups),
        Text(
          [
            e.subject,
            if (e.term != null) EgyptDefaults.terms[e.term!.wire] ?? '',
            e.examDate,
            '${e.durationMinutes} دقيقة',
          ].where((s) => s.isNotEmpty).join(' · '),
          style: MdType.body.copyWith(color: c.textMuted),
        ),
        const SizedBox(height: MdSpace.s2),
        Text(
          'الأسئلة: ${e.questionCount}'
          '${e.essayCount > 0 ? ' (منها ${e.essayCount} مقالي)' : ''}'
          ' · الدرجة الكلية: ${e.marksPool.toWire()}',
          key: const Key('examSummary'),
          style: MdType.body.copyWith(color: c.textMuted),
        ),
        if (canRun && moves.isNotEmpty) ...[
          const SizedBox(height: MdSpace.s6),
          Text('الحالة', style: MdType.titleM.copyWith(color: c.text)),
          const SizedBox(height: MdSpace.s2),
          _statusMoves(e, moves),
        ],
        if (canRun && widget.prep != null && widget.lan != null)
          _lanSection(e, widget.prep!, widget.lan!),
        if (context.can(kViewResults)) ...[
          const SizedBox(height: MdSpace.s6),
          MdButton(
            key: const Key('openResults'),
            label: 'النتائج',
            kind: MdButtonKind.secondary,
            expand: true,
            onPressed: () => context.push<void>(examResultsRoute(e.id)),
          ),
        ],
        if (canAuthor) ...[
          const SizedBox(height: MdSpace.s6),
          MdButton(
            key: const Key('pickQuestions'),
            label: 'اختيار الأسئلة',
            kind: MdButtonKind.secondary,
            expand: true,
            onPressed: () => context.push<void>(examQuestionsRoute(e.id)),
          ),
          const SizedBox(height: MdSpace.s2),
          MdButton(
            key: const Key('editExam'),
            label: 'تعديل الامتحان',
            kind: MdButtonKind.secondary,
            expand: true,
            onPressed: () => context.push<void>(examEditRoute(e.id)),
          ),
          const SizedBox(height: MdSpace.s2),
          MdButton(
            key: const Key('deleteExam'),
            label: 'حذف الامتحان',
            kind: MdButtonKind.danger,
            expand: true,
            onPressed: () => _delete(e),
          ),
        ],
      ],
    );
  }
}

/// The group's name, looked up in the groups feed.
class _GroupLine extends StatelessWidget {
  const _GroupLine({required this.groupId, required this.groups});

  final String groupId;
  final GroupsAccess? groups;

  @override
  Widget build(BuildContext context) {
    final g = groups;
    if (g == null) return const SizedBox.shrink();
    return StreamBuilder<List<GroupEntry>>(
      stream: g.watchAll(),
      builder: (context, snap) {
        final hit = (snap.data ?? const <GroupEntry>[]).where(
          (e) => e.group.id == groupId,
        );
        if (hit.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s1),
          child: Text(
            hit.first.group.name,
            style: MdType.body.copyWith(color: MdColors.of(context).text),
          ),
        );
      },
    );
  }
}
