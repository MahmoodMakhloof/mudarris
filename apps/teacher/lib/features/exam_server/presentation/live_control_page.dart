import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../app/permission_gate.dart';
import '../../exams/exam_routes.dart';
import '../data/exam_server.dart';
import '../data/submission_sink.dart';
import 'exam_server_bloc.dart';

const kHotspotHintAr =
    'شغّل نقطة الاتصال (Hotspot) على هذا الهاتف واطلب من الطلاب الاتصال بها.';

/// `mm:ss` (or `h:mm:ss`) with Western digits.
String clockText(Duration d) {
  final total = d.inSeconds < 0 ? 0 : d.inSeconds;
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = total % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
}

/// The running exam: hotspot guidance, the clock, students and presence, raised
/// hands, the approve queue, and pause / resume / extend / end / broadcast.
/// Everything needs `run_exams` (the server routes use it too); without it the
/// page is empty (fails closed).
class LiveControlPage extends StatelessWidget {
  const LiveControlPage({
    super.key,
    required this.cubit,
    required this.examId,
    this.clockTick = const Duration(seconds: 1),
  });

  final ExamServerCubit cubit;
  final String examId;

  /// How often the clock moves between server pushes (zero turns it off).
  final Duration clockTick;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const MdAppBar(
        title: 'الامتحان المباشر',
        section: MdSection.exam,
      ),
      body: PermissionGate(
        perm: kRunExams,
        child: BlocProvider<ExamServerCubit>.value(
          value: cubit,
          child: BlocBuilder<ExamServerCubit, ExamServerState>(
            builder: (context, state) =>
                _Body(state: state, examId: examId, tick: clockTick),
          ),
        ),
      ),
    );
  }
}

class _Body extends StatefulWidget {
  const _Body({required this.state, required this.examId, required this.tick});

  final ExamServerState state;
  final String examId;
  final Duration tick;

  @override
  State<_Body> createState() => _BodyState();
}

class _BodyState extends State<_Body> {
  final _text = TextEditingController();
  Timer? _ticker;

  /// Seconds since the last server push; the clock shows the pushed time minus
  /// this while the exam runs.
  int _elapsed = 0;

  @override
  void initState() {
    super.initState();
    if (widget.tick > Duration.zero) {
      _ticker = Timer.periodic(widget.tick, (_) {
        if (!mounted) return;
        final st = widget.state;
        if (st.live && st.started && !st.paused) {
          setState(() => _elapsed++);
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant _Body old) {
    super.didUpdateWidget(old);
    if (!identical(old.state, widget.state)) _elapsed = 0;
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _text.dispose();
    super.dispose();
  }

  Future<bool> _confirm(
    BuildContext context, {
    required String title,
    required String body,
    required String action,
    required Key actionKey,
    bool danger = true,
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

  Future<void> _block(BuildContext context, StudentSessionInfo s) async {
    final cubit = context.read<ExamServerCubit>();
    final ok = await _confirm(
      context,
      title: 'حظر ${s.studentName}؟',
      body: 'هيتوقف عن الحل وورقته هتتسلّم زي ما هي. تقدر تفك الحظر بعدين.',
      action: 'حظر',
      actionKey: const Key('confirmBlock'),
    );
    if (ok) await cubit.block(s.studentId);
  }

  Future<void> _forceSubmit(BuildContext context, StudentSessionInfo s) async {
    final cubit = context.read<ExamServerCubit>();
    final ok = await _confirm(
      context,
      title: 'تسليم ورقة ${s.studentName}؟',
      body: 'الورقة هتتسلّم دلوقتي بإجاباته الحالية ومش هيقدر يكمّل.',
      action: 'سلّم',
      actionKey: const Key('confirmForceSubmit'),
    );
    if (ok) await cubit.forceSubmit(s.studentId);
  }

  Future<void> _unblock(BuildContext context, StudentSessionInfo s) async {
    final cubit = context.read<ExamServerCubit>();
    final choice = await showDialog<bool>(
      context: context,
      barrierColor: MdColors.of(context).scrim,
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        child: MdDialog(
          title: 'فك حظر ${s.studentName}؟',
          body:
              'يكمّل بنفس أسئلته وإجاباته، أو يبدأ محاولة جديدة بأسئلة جديدة.',
          actions: [
            MdButton(
              label: 'إلغاء',
              kind: MdButtonKind.ghost,
              onPressed: () => Navigator.of(dialogContext).pop(),
            ),
            MdButton(
              key: const Key('unblockNew'),
              label: 'أسئلة جديدة',
              kind: MdButtonKind.secondary,
              onPressed: () => Navigator.of(dialogContext).pop(true),
            ),
            MdButton(
              key: const Key('unblockSame'),
              label: 'نفس الأسئلة',
              onPressed: () => Navigator.of(dialogContext).pop(false),
            ),
          ],
        ),
      ),
    );
    if (choice != null) await cubit.unblock(s.studentId, newQuestions: choice);
  }

  Future<void> _end(BuildContext context) async {
    final cubit = context.read<ExamServerCubit>();
    final ok = await showDialog<bool>(
      context: context,
      barrierColor: MdColors.of(context).scrim,
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        child: MdDialog(
          title: 'إنهاء الامتحان؟',
          body:
              'هيتسلّم كل طالب لسه بيحل، وبعدها السيرفر هيقف والنتائج هتظهر لأولياء الأمور.',
          actions: [
            MdButton(
              label: 'إلغاء',
              kind: MdButtonKind.ghost,
              onPressed: () => Navigator.of(dialogContext).pop(false),
            ),
            MdButton(
              key: const Key('confirmEnd'),
              label: 'إنهاء',
              kind: MdButtonKind.danger,
              onPressed: () => Navigator.of(dialogContext).pop(true),
            ),
          ],
        ),
      ),
    );
    if (ok == true) await cubit.end();
  }

  void _send(BuildContext context) {
    final t = _text.text.trim();
    if (t.isEmpty) return;
    context.read<ExamServerCubit>().broadcast(t);
    _text.clear();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    if (!state.live) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            MdEmptyState(
              title: 'سيرفر الامتحان مش شغّال',
              body:
                  state.error ??
                  'ابدأ الامتحان على الشبكة المحلية من صفحة الامتحان.',
            ),
            if (state.finishPending)
              Padding(
                padding: const EdgeInsetsDirectional.only(top: MdSpace.s3),
                child: MdButton(
                  key: const Key('retryFinish'),
                  label: 'إعادة المحاولة',
                  onPressed: context.read<ExamServerCubit>().retryFinish,
                ),
              ),
          ],
        ),
      );
    }
    if (state.examId != null && state.examId != widget.examId) {
      return const Center(
        child: MdEmptyState(
          title: 'امتحان تاني شغّال',
          body: 'سيرفر الامتحان بيخدم امتحانًا آخر دلوقتي. أنهِه الأول.',
        ),
      );
    }
    final cubit = context.read<ExamServerCubit>();
    final waiting = state.waiting;
    final students = [
      for (final s in state.sessions)
        if (!s.pendingApproval) s,
    ];
    final clock = clockText(
      state.started && !state.paused
          ? state.remaining - Duration(seconds: _elapsed)
          : state.remaining,
    );
    return ListView(
      padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s6),
      children: [
        MdBand(
          section: MdSection.exam,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!state.started)
                const MdPill(label: 'في انتظار البدء', tone: MdPillTone.caution)
              else if (state.paused)
                const MdPill(label: 'متوقف مؤقتًا', tone: MdPillTone.warn)
              else
                const MdPill(label: 'جارٍ', tone: MdPillTone.ok),
              MdClock(clock, key: const Key('clock'), part: 'فاضل'),
              const SizedBox(height: MdSpace.s3),
              if (!state.started)
                MdButton(
                  key: const Key('beginExam'),
                  label: 'ابدأ الامتحان للطلاب',
                  expand: true,
                  onPressed: cubit.begin,
                )
              else ...[
                if (state.paused)
                  MdButton(
                    key: const Key('resume'),
                    label: 'استئناف',
                    expand: true,
                    onPressed: cubit.resume,
                  )
                else
                  MdButton(
                    key: const Key('pause'),
                    label: 'إيقاف مؤقت',
                    expand: true,
                    onPressed: cubit.pause,
                  ),
                const SizedBox(height: MdSpace.s2),
                Row(
                  spacing: MdSpace.s2,
                  children: [
                    for (final minutes in const [5, 10])
                      Expanded(
                        child: MdButton(
                          key: Key('extend:$minutes'),
                          label: 'زوّد $minutes دقايق',
                          kind: MdButtonKind.ghost,
                          expand: true,
                          onPressed: () => cubit.extend(minutes),
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: _below(context, cubit, waiting, students),
          ),
        ),
      ],
    );
  }

  /// How students get in, what the teacher has to answer, and every student.
  List<Widget> _below(
    BuildContext context,
    ExamServerCubit cubit,
    List<StudentSessionInfo> waiting,
    List<StudentSessionInfo> students,
  ) {
    final state = widget.state;
    final c = MdColors.of(context);
    return [
      if (state.error != null) ...[
        Text(
          state.error!,
          key: const Key('liveError'),
          style: MdType.body.copyWith(color: c.warn),
        ),
        const SizedBox(height: MdSpace.s3),
      ],
      if (state.problem != null) ...[
        Text(
          state.problem!,
          key: const Key('serverProblem'),
          style: MdType.body.copyWith(color: c.warn),
        ),
        const SizedBox(height: MdSpace.s3),
      ],
      MdCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              kHotspotHintAr,
              key: const Key('hotspotHint'),
              style: MdType.body.copyWith(color: c.text),
            ),
            if (state.port != null) ...[
              const SizedBox(height: MdSpace.s3),
              if (state.studentUrl != null) ...[
                Text(
                  'عنوان الطالب (اكتبه في المتصفح):',
                  style: MdType.bodyS.copyWith(color: c.textMuted),
                ),
                const SizedBox(height: MdSpace.s1),
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: SelectableText(
                    state.studentUrl!,
                    key: const Key('studentUrl'),
                    style: MdType.titleL.copyWith(color: c.text),
                  ),
                ),
                const SizedBox(height: MdSpace.s2),
                Center(
                  child: QrImageView(
                    key: const Key('studentQr'),
                    data: state.studentUrl!,
                    size: 180,
                    padding: const EdgeInsets.all(MdSpace.s2),
                    backgroundColor: c.surface,
                    eyeStyle: QrEyeStyle(
                      eyeShape: QrEyeShape.square,
                      color: c.text,
                    ),
                    dataModuleStyle: QrDataModuleStyle(
                      dataModuleShape: QrDataModuleShape.square,
                      color: c.text,
                    ),
                  ),
                ),
                const SizedBox(height: MdSpace.s2),
                MdButton(
                  key: const Key('copyUrl'),
                  label: 'نسخ العنوان',
                  kind: MdButtonKind.ghost,
                  dense: true,
                  expand: true,
                  onPressed: () =>
                      Clipboard.setData(ClipboardData(text: state.studentUrl!)),
                ),
              ] else
                Text(
                  'مش قادرين نعرف عنوان الهاتف على الشبكة. اتأكد إن الـ Hotspot شغّال.',
                  key: const Key('noStudentUrl'),
                  style: MdType.bodyS.copyWith(color: c.warn),
                ),
              const SizedBox(height: MdSpace.s2),
              Text(
                'المنفذ: ${state.port}',
                style: MdType.bodyS.copyWith(color: c.textMuted),
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: MdSpace.s4),
      MdTextField(
        key: const Key('broadcastText'),
        label: 'رسالة لكل الطلاب',
        controller: _text,
        onSubmitted: (_) => _send(context),
      ),
      const SizedBox(height: MdSpace.s2),
      MdButton(
        key: const Key('sendBroadcast'),
        label: 'إرسال',
        kind: MdButtonKind.secondary,
        onPressed: () => _send(context),
      ),
      if (waiting.isNotEmpty) ...[
        const SizedBox(height: MdSpace.s6),
        Row(
          children: [
            Expanded(
              child: Text(
                'في انتظار الموافقة (${waiting.length})',
                style: MdType.titleL.copyWith(color: c.text),
              ),
            ),
            MdButton(
              key: const Key('approveAll'),
              label: 'وافق على الكل',
              kind: MdButtonKind.ghost,
              dense: true,
              onPressed: cubit.approveAll,
            ),
          ],
        ),
        const SizedBox(height: MdSpace.s2),
        MdListGroup(
          children: [
            for (final s in waiting)
              MdListRow(
                key: Key('waiting:${s.studentId}'),
                title: s.studentName,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    MdButton(
                      key: Key('reject:${s.studentId}'),
                      label: 'رفض',
                      kind: MdButtonKind.ghost,
                      dense: true,
                      onPressed: () => cubit.reject(s.studentId),
                    ),
                    const SizedBox(width: MdSpace.s1),
                    MdButton(
                      key: Key('approve:${s.studentId}'),
                      label: 'موافقة',
                      dense: true,
                      onPressed: () => cubit.approve(s.studentId),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
      const SizedBox(height: MdSpace.s6),
      Text(
        'الطلاب (${students.length})',
        style: MdType.titleL.copyWith(color: c.text),
      ),
      const SizedBox(height: MdSpace.s2),
      if (students.isEmpty)
        Text('لسه محدش دخل.', style: MdType.body.copyWith(color: c.textMuted)),
      for (final s in students)
        _StudentRow(
          session: s,
          cubit: cubit,
          onBlock: () => _block(context, s),
          onUnblock: () => _unblock(context, s),
          onForceSubmit: () => _forceSubmit(context, s),
        ),
      const SizedBox(height: MdSpace.s6),
      MdButton(
        key: const Key('endExam'),
        label: 'إنهاء الامتحان',
        kind: MdButtonKind.danger,
        expand: true,
        onPressed: () => _end(context),
      ),
    ];
  }
}

String _statusLabel(StudentSessionInfo s) => switch (s.status) {
  SnapshotStatus.submitted => 'سلّم',
  SnapshotStatus.blocked => 'محظور',
  SnapshotStatus.timedOut => 'الوقت خلص',
  SnapshotStatus.inProgress => 'بيحل',
};

class _StudentRow extends StatelessWidget {
  const _StudentRow({
    required this.session,
    required this.cubit,
    required this.onBlock,
    required this.onUnblock,
    required this.onForceSubmit,
  });

  final StudentSessionInfo session;
  final ExamServerCubit cubit;
  final VoidCallback onBlock;
  final VoidCallback onUnblock;
  final VoidCallback onForceSubmit;

  @override
  Widget build(BuildContext context) {
    final s = session;
    final c = MdColors.of(context);
    final violet = MdSection.exam.color;
    final actions = [
      if (s.handRaised)
        MdButton(
          key: Key('hand:${s.studentId}'),
          label: 'رفع إيده',
          dense: true,
          onPressed: () => cubit.answerHand(s.studentId),
        ),
      if (s.status == SnapshotStatus.inProgress) ...[
        MdButton(
          key: Key('forceSubmit:${s.studentId}'),
          label: 'تسليم',
          kind: MdButtonKind.ghost,
          dense: true,
          onPressed: onForceSubmit,
        ),
        MdButton(
          key: Key('block:${s.studentId}'),
          label: 'حظر',
          kind: MdButtonKind.ghost,
          dense: true,
          onPressed: onBlock,
        ),
      ],
      if (s.isBlocked)
        MdButton(
          key: Key('unblock:${s.studentId}'),
          label: 'فك الحظر',
          kind: MdButtonKind.secondary,
          dense: true,
          onPressed: onUnblock,
        ),
    ];
    return Padding(
      padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
      child: MdCard(
        key: Key('student:${s.studentId}'),
        padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 14, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    s.studentName,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: MdType.titleM.copyWith(color: c.text, height: 1.25),
                  ),
                ),
                if (s.isAway)
                  MdPill(
                    key: Key('away:${s.studentId}'),
                    label: 'خرج من الصفحة',
                    tone: MdPillTone.warn,
                  )
                else if (s.isHeartbeatLost)
                  const MdPill(label: 'انقطع الاتصال', tone: MdPillTone.warn)
                else
                  MdPill(
                    label: _statusLabel(s),
                    tone: s.isBlocked
                        ? MdPillTone.warn
                        : s.isSubmitted
                        ? MdPillTone.neutral
                        : MdPillTone.ok,
                  ),
              ],
            ),
            if (s.handRaised && s.handNote != null)
              Text(s.handNote!, style: MdType.body.copyWith(color: c.text)),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: MdProgressBar(
                    value: s.totalQuestions == 0
                        ? 0
                        : s.answeredCount / s.totalQuestions,
                    height: 10,
                    color: violet,
                    track: c.tint(violet),
                  ),
                ),
                const SizedBox(width: MdSpace.s3),
                Text(
                  '${s.answeredCount}/${s.totalQuestions}',
                  style: MdType.bodyS.copyWith(color: c.textMuted),
                ),
              ],
            ),
            if (actions.isNotEmpty) ...[
              const SizedBox(height: MdSpace.s2),
              Wrap(
                spacing: MdSpace.s2,
                runSpacing: MdSpace.s2,
                children: actions,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
