import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../../data/repos/exam_files_repository.dart';
import '../data/exam_prep_service.dart';
import '../data/lan_secret_store.dart';
import 'exam_server_bloc.dart';

/// The Arabic line for one failed prepare step (never the raw error).
String prepErrorAr(Object e) => switch (e) {
  LanSecretUnavailable() =>
    'مفتاح الشبكة المحلية مش متاح دلوقتي. جرّب تاني بإنترنت.',
  _ => examFilesErrorAr(e),
};

/// What is missing, named for the start button's tooltip.
List<String> missingItems(PrepStatus s) => [
  if (s.missingQuestions || s.staleHash) kPrepQuestionsAr,
  if (s.missingEssays) kPrepEssaysAr,
  if (s.missingImages > 0) imagesLabel(s),
  if (s.missingSecret) kPrepSecretAr,
];

const kResumePromptAr =
    'الامتحان كان شغّال قبل ما التطبيق يتقفل. اضغط «كمّل الامتحان» عشان ترجع من حيث وقفت.';
const kPrepQuestionsAr = 'الأسئلة';
const kPrepEssaysAr = 'الأسئلة المقالية';
const kPrepSecretAr = 'مفتاح الشبكة المحلية';

String imagesLabel(PrepStatus s) =>
    'الصور (${s.totalImages - s.missingImages}/${s.totalImages})';

/// The LAN checklist of one exam with "Prepare now" and "Start on LAN". Start
/// stays disabled until [PrepStatus.ready]; its tooltip names what is missing.
class PrepCard extends StatefulWidget {
  const PrepCard({
    super.key,
    required this.examId,
    required this.prep,
    required this.lan,
    this.onStarted,
  });

  final String examId;
  final ExamPrepService prep;
  final ExamServerCubit lan;

  /// Called after the server started (the page opens the live control).
  final VoidCallback? onStarted;

  @override
  State<PrepCard> createState() => _PrepCardState();
}

class _PrepCardState extends State<PrepCard> {
  PrepStatus? _status;
  bool _busy = false;
  List<String> _errors = const [];
  bool _resumable = false;

  @override
  void initState() {
    super.initState();
    _load();
    unawaited(_checkResume());
  }

  Future<void> _checkResume() async {
    final r = await widget.lan.canResume(widget.examId);
    if (mounted && r != _resumable) setState(() => _resumable = r);
  }

  Future<void> _load() async {
    try {
      final s = await widget.prep.status(widget.examId);
      if (mounted) setState(() => _status = s);
    } on Object {
      if (mounted) {
        setState(() => _errors = const ['تعذّر قراءة حالة التجهيز من الجهاز.']);
      }
    }
  }

  Future<void> _prepare() async {
    setState(() {
      _busy = true;
      _errors = const [];
    });
    try {
      final r = await widget.prep.prepare(widget.examId);
      if (!mounted) return;
      setState(() {
        _status = r.status;
        _errors = {for (final e in r.errors) prepErrorAr(e)}.toList();
      });
    } on Object catch (e) {
      if (mounted) setState(() => _errors = [prepErrorAr(e)]);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _otherLive(BuildContext context) => showDialog<void>(
    context: context,
    barrierColor: MdColors.of(context).scrim,
    builder: (dialogContext) => Dialog(
      backgroundColor: Colors.transparent,
      child: MdDialog(
        title: 'امتحان تاني شغّال',
        body:
            'سيرفر الامتحان بيخدم امتحانًا آخر دلوقتي. أنهِه الأول وبعدين ابدأ ده.',
        actions: [
          MdButton(
            key: const Key('otherLiveOk'),
            label: 'تمام',
            onPressed: () => Navigator.of(dialogContext).pop(),
          ),
        ],
      ),
    ),
  );

  Future<void> _start(BuildContext context) async {
    if (widget.lan.liveElsewhere(widget.examId)) {
      await _otherLive(context);
      return;
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _busy = true);
    await widget.lan.start(widget.examId);
    if (!mounted) return;
    setState(() => _busy = false);
    final error = widget.lan.state.error;
    if (widget.lan.state.phase == LanPhase.error && error != null) {
      messenger?.showSnackBar(SnackBar(content: Text(error)));
      return;
    }
    widget.onStarted?.call();
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final s = _status;
    final ready = s?.ready ?? false;
    final start = MdButton(
      key: const Key('startOnLan'),
      label: _resumable ? 'كمّل الامتحان' : 'ابدأ على الشبكة المحلية',
      expand: true,
      loading: _busy && ready,
      onPressed: ready && !_busy ? () => _start(context) : null,
    );
    return MdCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const MdIconTile(
                Icons.wifi_tethering_rounded,
                section: MdSection.exam,
              ),
              const SizedBox(width: MdSpace.s3),
              Expanded(
                child: Text(
                  'تجهيز الامتحان للشبكة المحلية',
                  style: MdType.titleM.copyWith(color: c.text),
                ),
              ),
            ],
          ),
          const SizedBox(height: MdSpace.s3),
          if (_resumable)
            Padding(
              padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
              child: Text(
                kResumePromptAr,
                key: const Key('resumePrompt'),
                style: MdType.body.copyWith(color: c.primaryText),
              ),
            ),
          if (s == null)
            const Center(child: CircularProgressIndicator())
          else ...[
            _Line(
              label: kPrepQuestionsAr,
              ok: !s.missingQuestions && !s.staleHash,
            ),
            if (s.missingEssays) const _Line(label: kPrepEssaysAr, ok: false),
            _Line(label: imagesLabel(s), ok: s.missingImages == 0),
            _Line(label: kPrepSecretAr, ok: !s.missingSecret),
            if (s.staleHash)
              Padding(
                padding: const EdgeInsetsDirectional.only(top: MdSpace.s1),
                child: Text(
                  'الامتحان اتعدّل بعد آخر تجهيز. جهّزه تاني بالإنترنت.',
                  key: const Key('prepStale'),
                  style: MdType.bodyS.copyWith(color: c.warn),
                ),
              ),
          ],
          for (final e in _errors)
            Padding(
              padding: const EdgeInsetsDirectional.only(top: MdSpace.s1),
              child: Text(e, style: MdType.bodyS.copyWith(color: c.warn)),
            ),
          const SizedBox(height: MdSpace.s3),
          MdButton(
            key: const Key('prepareNow'),
            label: 'جهّز الآن',
            kind: MdButtonKind.ghost,
            expand: true,
            loading: _busy && !ready,
            onPressed: _busy ? null : _prepare,
          ),
          const SizedBox(height: MdSpace.s2),
          if (s != null && !ready)
            Tooltip(
              message: 'ناقص: ${missingItems(s).join('، ')}',
              triggerMode: TooltipTriggerMode.tap,
              child: start,
            )
          else
            start,
        ],
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.label, required this.ok});

  final String label;
  final bool ok;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return Padding(
      padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s1),
      child: Row(
        children: [
          Icon(
            ok ? Icons.check_circle : Icons.cancel,
            size: 18,
            color: ok ? c.ok : c.warn,
          ),
          const SizedBox(width: MdSpace.s2),
          Text(label, style: MdType.body.copyWith(color: c.text)),
        ],
      ),
    );
  }
}
