import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../core/count_label.dart';
import '../../core/day_label.dart';
import '../../core/egypt_defaults.dart';
import '../../data/repos/exam_results_repository.dart';
import '../../data/repos/exams_repository.dart';
import '../../data/repos/groups_repository.dart';
import '../exam_paper/paper_steps.dart';
import '../exam_server/data/exam_prep_service.dart';
import '../exam_server/presentation/exam_server_bloc.dart';
import '../exam_server/presentation/prep_card.dart';
import 'exam_labels.dart';
import 'exam_routes.dart';
import 'result_labels.dart';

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
    this.syncNow,
    this.results,
  });

  final ExamsAccess exams;
  final String examId;
  final GroupsAccess? groups;

  /// LAN exam prep and control; without them the LAN card is not shown (no
  /// network layer).
  final ExamPrepService? prep;
  final ExamServerCubit? lan;

  /// Sends what is waiting on this phone and fetches what is new.
  final Future<void> Function()? syncNow;

  /// How many papers were marked so far.
  final ExamResultsAccess? results;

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
        body: 'النتايج هتظهر لأولياء الأمور، والطلاب مش هيقدروا يدخلوا تاني.',
        action: 'إنهاء',
        actionKey: const Key('confirmFinish'),
      );
      if (!ok) return;
    }
    setState(() => _busy = true);
    try {
      await widget.exams.setStatus(exam.id, to);
    } on Object {
      await _failed('الحالة متغيّرتش. جرّب تاني.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(ExamRow exam) async {
    final ok = await _confirm(
      title: 'حذف الامتحان؟',
      body: '«${exam.title}» هيتحذف، ونتايج الطلاب بتفضل محفوظة.',
      action: 'حذف',
      actionKey: const Key('confirmDelete'),
      danger: true,
    );
    if (!ok) return;
    try {
      await widget.exams.delete(exam.id);
      if (mounted && context.canPop()) context.pop();
    } on Object {
      await _failed('متحذفش. جرّب تاني.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const MdAppBar(title: 'الامتحان', section: MdSection.exam),
      body: PermissionGate(
        perm: kViewExams,
        child: StreamBuilder<ExamEntry?>(
          stream: widget.exams.watchOne(widget.examId),
          builder: (context, snap) {
            if (snap.hasError) {
              return const Center(
                child: MdEmptyState(
                  title: 'مقدرناش نحمّل الامتحان',
                  body: 'جرّب تاني بعد شوية.',
                ),
              );
            }
            if (!snap.hasData && snap.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            final entry = snap.data;
            if (entry == null) {
              return const Center(
                child: MdEmptyState(title: 'الامتحان مش موجود'),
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

  /// The files are made by the server, so the exam goes there first, marked ready.
  Future<void> _sendReady(ExamRow e) async {
    if (e.status == ExamStatus.draft) {
      await widget.exams.setStatus(e.id, ExamStatus.ready);
    }
    try {
      await widget.syncNow?.call();
    } on Object {
      // Without the internet the files say so themselves.
    }
  }

  /// The next step of an exam taken on the students' phones, or the way back into
  /// the live control when its server is already up.
  Widget _lanSection(ExamRow e, ExamPrepService prep, ExamServerCubit lan) {
    if (e.status == ExamStatus.finished) return const SizedBox.shrink();
    return BlocBuilder<ExamServerCubit, ExamServerState>(
      bloc: lan,
      builder: (context, state) => Padding(
        padding: const EdgeInsetsDirectional.only(top: MdSpace.s5),
        child: state.live && state.examId == e.id
            ? MdButton(
                key: const Key('openLive'),
                label: 'متابعة الامتحان المباشر',
                expand: true,
                onPressed: () => _openLive(e.id),
              )
            : PrepCard(
                key: const Key('prepCard'),
                examId: e.id,
                status: e.status,
                prep: prep,
                lan: lan,
                onPrepare: () => _sendReady(e),
                onStarted: () => _openLive(e.id),
              ),
      ),
    );
  }

  /// The status buttons. While the LAN server is live for this exam they are disabled:
  /// a generic "finish" would leave the server running and refuse the students' last
  /// answers, and pause/resume would drift from the server's own clock (B-I1). The
  /// live page owns those moves.
  ///
  /// With [quiet] they are the way out and not the next step, which the LAN card has.
  Widget _statusMoves(ExamRow e, List<ExamStatus> moves, {bool quiet = false}) {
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
              kind: quiet
                  ? MdButtonKind.ghost
                  : to == ExamStatus.running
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
    final canRun = context.can(kRunExams);
    final canAuthor = context.can(kCreateExamsPerm);
    final moves = allowedTransitions(e.status, e.kind);
    return ListView(
      padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s6),
      children: [
        MdBand(
          section: MdSection.exam,
          overlap: MdCard(
            key: const Key('examSummary'),
            raised: true,
            child: Row(
              children: e.marksOnly
                  ? [_Figure(markText(e.paperTotal!), 'الدرجة النهائية')]
                  : [
                      _Figure(
                        '${e.questionCount}',
                        questionWordAr(e.questionCount),
                      ),
                      if (e.essayCount > 0)
                        _Figure('${e.essayCount}', 'منها مقالي'),
                      _Figure(markText(e.marksPool), 'درجة'),
                      _Figure('${e.durationMinutes}', 'دقيقة'),
                    ],
            ),
          ),
          child: Builder(
            builder: (context) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  e.title,
                  style: MdType.displayL.copyWith(
                    color: MdColors.of(context).text,
                  ),
                ),
                const SizedBox(height: MdSpace.s1),
                _GroupLine(groupId: e.groupId, groups: widget.groups),
                Text(
                  [
                    e.subject,
                    if (e.term != null) EgyptDefaults.terms[e.term!.wire] ?? '',
                    dayLabelAr(e.examDate),
                  ].where((s) => s.isNotEmpty).join('، '),
                  style: MdType.body.copyWith(color: MdColors.of(context).text),
                ),
                const SizedBox(height: MdSpace.s3),
                Wrap(
                  spacing: MdSpace.s1,
                  runSpacing: MdSpace.s1,
                  children: [
                    MdPill(
                      label: examStateLabel(e),
                      tone: examStatusTone(e.status),
                    ),
                    MdPill(label: examKindLabel(e.kind)),
                    if (entry.pending)
                      const MdPill(
                        label: 'لسه بيتزامن',
                        tone: MdPillTone.caution,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.symmetric(
            horizontal: MdSpace.s4,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: _actions(e, moves, canRun, canAuthor),
          ),
        ),
      ],
    );
  }

  List<Widget> _actions(
    ExamRow e,
    List<ExamStatus> moves,
    bool canRun,
    bool canAuthor,
  ) {
    final c = MdColors.of(context);
    final prep = widget.prep;
    final lan = widget.lan;
    // Taken on the students' phones: this phone opens it, so there is nothing to start by its status alone.
    final onPhones =
        e.kind == ExamKind.online && canRun && prep != null && lan != null;
    final empty =
        e.status == ExamStatus.draft && !e.marksOnly && e.questionCount == 0;
    final onPaper = e.kind == ExamKind.paper && !e.marksOnly && !empty;
    if (onPhones) {
      moves = [
        for (final to in moves)
          if (e.status == ExamStatus.finished ||
              to == ExamStatus.draft ||
              to == ExamStatus.finished)
            to,
      ];
    }
    return [
      if (empty) ...[
        const SizedBox(height: MdSpace.s5),
        if (canAuthor)
          MdButton(
            key: const Key('firstQuestions'),
            label: 'اختار الأسئلة',
            expand: true,
            onPressed: () => context.push<void>(examQuestionsRoute(e.id)),
          )
        else
          Text(
            'لسه مفيش أسئلة في الامتحان ده.',
            style: MdType.body.copyWith(color: c.textMuted),
          ),
      ] else if (onPaper) ...[
        const SizedBox(height: MdSpace.s5),
        PaperSteps(
          exam: e,
          busy: _busy,
          results: widget.results,
          onReady: () async {
            setState(() => _busy = true);
            await _sendReady(e);
            if (mounted) setState(() => _busy = false);
          },
          onFinish: () => _move(e, ExamStatus.finished),
          onHide: () => _move(e, ExamStatus.running),
          onDraft: () => _move(e, ExamStatus.draft),
        ),
      ] else if (onPhones) ...[
        _lanSection(e, prep, lan),
        if (moves.isNotEmpty) ...[
          const SizedBox(height: MdSpace.s3),
          _statusMoves(e, moves, quiet: true),
        ],
      ],
      if (e.marksOnly && context.can(kGradeExams)) ...[
        const SizedBox(height: MdSpace.s4),
        MdButton(
          key: const Key('enterMarks'),
          label: 'رصد الدرجات',
          icon: Icons.edit_note_rounded,
          expand: true,
          onPressed: () => context.push<void>(examPaperRoute(e.id)),
        ),
      ],
      // Marks by hand are shown to the families from their own page; there is nothing to run.
      if (canRun &&
          moves.isNotEmpty &&
          !e.marksOnly &&
          !onPhones &&
          !onPaper &&
          !empty) ...[
        const SizedBox(height: MdSpace.s6),
        Text('الحالة', style: MdType.titleM.copyWith(color: c.text)),
        const SizedBox(height: MdSpace.s2),
        _statusMoves(e, moves),
      ],
      if (context.can(kViewResults) || canAuthor) ...[
        const SizedBox(height: MdSpace.s5),
        MdListGroup(
          children: [
            if (context.can(kViewResults))
              _row(
                'openResults',
                'النتايج',
                Icons.leaderboard_outlined,
                () => context.push<void>(examResultsRoute(e.id)),
              ),
            // Somebody always comes without a phone: an exam for phones can be printed and marked too.
            if (e.kind == ExamKind.online &&
                e.questionCount > 0 &&
                e.status != ExamStatus.draft) ...[
              if (canRun)
                _row(
                  'printExam',
                  'طباعة ورق للي من غير موبايل',
                  Icons.print_outlined,
                  () => context.push<void>(examPrintRoute(e.id)),
                ),
              if (context.can(kGradeExams))
                _row(
                  'paperEntry',
                  'تسجيل ورقة',
                  Icons.edit_note_rounded,
                  () => context.push<void>(examPaperRoute(e.id)),
                ),
            ],
            if (canAuthor) ...[
              if (!e.marksOnly && !empty)
                _row(
                  'pickQuestions',
                  'اختيار الأسئلة',
                  Icons.checklist_rounded,
                  () => context.push<void>(examQuestionsRoute(e.id)),
                ),
              _row(
                'editExam',
                'تعديل الامتحان',
                Icons.edit_outlined,
                () => context.push<void>(examEditRoute(e.id)),
              ),
            ],
          ],
        ),
      ],
      if (canAuthor) ...[
        const SizedBox(height: MdSpace.s5),
        MdButton(
          key: const Key('deleteExam'),
          label: 'حذف الامتحان',
          kind: MdButtonKind.danger,
          expand: true,
          onPressed: () => _delete(e),
        ),
      ],
    ];
  }

  Widget _row(String key, String title, IconData icon, VoidCallback onTap) =>
      MdListRow(
        key: Key(key),
        title: title,
        leading: MdIconTile(icon, section: MdSection.exam),
        trailing: const Icon(Icons.chevron_right_rounded, size: 22),
        onTap: onTap,
      );
}

/// One figure of the exam over its word.
class _Figure extends StatelessWidget {
  const _Figure(this.value, this.label);

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return Expanded(
      child: Column(
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: MdRollingText(
              value,
              style: MdType.displayL.copyWith(color: c.text, height: 1.2),
            ),
          ),
          Text(
            label,
            maxLines: 1,
            style: MdType.bodyS.copyWith(color: c.textMuted),
          ),
        ],
      ),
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
            style: MdType.titleM.copyWith(color: MdColors.of(context).text),
          ),
        );
      },
    );
  }
}
