import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_design/mudarris_design.dart';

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
  const LiveControlPage({super.key, required this.cubit, required this.examId});

  final ExamServerCubit cubit;
  final String examId;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('الامتحان المباشر')),
      body: PermissionGate(
        perm: kRunExams,
        child: BlocProvider<ExamServerCubit>.value(
          value: cubit,
          child: BlocBuilder<ExamServerCubit, ExamServerState>(
            builder: (context, state) => _Body(state: state, examId: examId),
          ),
        ),
      ),
    );
  }
}

class _Body extends StatefulWidget {
  const _Body({required this.state, required this.examId});

  final ExamServerState state;
  final String examId;

  @override
  State<_Body> createState() => _BodyState();
}

class _BodyState extends State<_Body> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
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
    final c = MdColors.of(context);
    if (!state.live) {
      return Center(
        child: MdEmptyState(
          title: 'سيرفر الامتحان مش شغّال',
          body:
              state.error ??
              'ابدأ الامتحان على الشبكة المحلية من صفحة الامتحان.',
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
    return ListView(
      padding: const EdgeInsetsDirectional.all(MdSpace.s4),
      children: [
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
                const SizedBox(height: MdSpace.s1),
                Text(
                  'المنفذ: ${state.port}',
                  style: MdType.caption.copyWith(color: c.textMuted),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: MdSpace.s3),
        if (state.problem != null) ...[
          Text(
            state.problem!,
            key: const Key('serverProblem'),
            style: MdType.body.copyWith(color: c.warn),
          ),
          const SizedBox(height: MdSpace.s3),
        ],
        Row(
          children: [
            Text(
              clockText(state.remaining),
              key: const Key('clock'),
              style: MdType.titleL.copyWith(color: c.text),
            ),
            const SizedBox(width: MdSpace.s2),
            if (!state.started)
              const MdPill(label: 'في انتظار البدء', tone: MdPillTone.gold)
            else if (state.paused)
              const MdPill(label: 'متوقف مؤقتًا', tone: MdPillTone.warn)
            else
              const MdPill(label: 'جارٍ', tone: MdPillTone.ok),
          ],
        ),
        const SizedBox(height: MdSpace.s3),
        if (!state.started)
          MdButton(
            key: const Key('beginExam'),
            label: 'ابدأ الامتحان للطلاب',
            expand: true,
            onPressed: cubit.begin,
          )
        else ...[
          Wrap(
            spacing: MdSpace.s2,
            runSpacing: MdSpace.s2,
            children: [
              if (state.paused)
                MdButton(
                  key: const Key('resume'),
                  label: 'استئناف',
                  onPressed: cubit.resume,
                )
              else
                MdButton(
                  key: const Key('pause'),
                  label: 'إيقاف مؤقت',
                  kind: MdButtonKind.secondary,
                  onPressed: cubit.pause,
                ),
              MdButton(
                key: const Key('extend:5'),
                label: 'زوّد 5 دقايق',
                kind: MdButtonKind.ghost,
                onPressed: () => cubit.extend(5),
              ),
              MdButton(
                key: const Key('extend:10'),
                label: 'زوّد 10 دقايق',
                kind: MdButtonKind.ghost,
                onPressed: () => cubit.extend(10),
              ),
            ],
          ),
        ],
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
                  style: MdType.titleM.copyWith(color: c.text),
                ),
              ),
              MdButton(
                key: const Key('approveAll'),
                label: 'وافق على الكل',
                kind: MdButtonKind.ghost,
                onPressed: cubit.approveAll,
              ),
            ],
          ),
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
                    onPressed: () => cubit.reject(s.studentId),
                  ),
                  const SizedBox(width: MdSpace.s1),
                  MdButton(
                    key: Key('approve:${s.studentId}'),
                    label: 'موافقة',
                    onPressed: () => cubit.approve(s.studentId),
                  ),
                ],
              ),
            ),
        ],
        const SizedBox(height: MdSpace.s6),
        Text(
          'الطلاب (${students.length})',
          style: MdType.titleM.copyWith(color: c.text),
        ),
        const SizedBox(height: MdSpace.s2),
        if (students.isEmpty)
          Text(
            'لسه محدش دخل.',
            style: MdType.body.copyWith(color: c.textMuted),
          ),
        for (final s in students) _StudentRow(session: s, cubit: cubit),
        const SizedBox(height: MdSpace.s6),
        MdButton(
          key: const Key('endExam'),
          label: 'إنهاء الامتحان',
          kind: MdButtonKind.danger,
          expand: true,
          onPressed: () => _end(context),
        ),
      ],
    );
  }
}

String _statusLabel(StudentSessionInfo s) => switch (s.status) {
  SnapshotStatus.submitted => 'سلّم',
  SnapshotStatus.blocked => 'محظور',
  SnapshotStatus.timedOut => 'الوقت خلص',
  SnapshotStatus.inProgress => 'بيحل',
};

class _StudentRow extends StatelessWidget {
  const _StudentRow({required this.session, required this.cubit});

  final StudentSessionInfo session;
  final ExamServerCubit cubit;

  @override
  Widget build(BuildContext context) {
    final s = session;
    final c = MdColors.of(context);
    return MdListRow(
      key: Key('student:${s.studentId}'),
      title: s.studentName,
      subtitle:
          '${_statusLabel(s)} · ${s.answeredCount}/${s.totalQuestions}'
          '${s.handRaised && s.handNote != null ? '\n${s.handNote}' : ''}',
      trailing: Wrap(
        spacing: MdSpace.s1,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (s.isAway)
            MdPill(
              key: Key('away:${s.studentId}'),
              label: 'خرج من الصفحة',
              tone: MdPillTone.warn,
            ),
          if (s.isHeartbeatLost)
            const MdPill(label: 'انقطع الاتصال', tone: MdPillTone.warn),
          if (s.handRaised)
            MdButton(
              key: Key('hand:${s.studentId}'),
              label: 'رفع إيده',
              kind: MdButtonKind.ghost,
              onPressed: () => cubit.answerHand(s.studentId),
            ),
          if (!s.handRaised && !s.isAway && !s.isHeartbeatLost)
            Icon(
              Icons.circle,
              size: 10,
              color: s.isSubmitted ? c.textMuted : c.ok,
            ),
        ],
      ),
    );
  }
}
