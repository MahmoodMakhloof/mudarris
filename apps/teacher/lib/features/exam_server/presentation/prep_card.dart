import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../../data/repos/exam_files_repository.dart';
import '../../settings/settings_widgets.dart' show FieldError;
import '../data/exam_prep_service.dart';
import '../data/lan_secret_store.dart';
import 'exam_server_bloc.dart';

/// The Arabic line for one failed prepare step (never the raw error).
String prepErrorAr(Object e) => switch (e) {
  LanSecretUnavailable() => 'محتاج اتصال بالإنترنت.',
  _ => examFilesErrorAr(e),
};

/// What did not reach this phone, by name.
List<String> missingItems(PrepStatus s) => [
  if (s.missingQuestions || s.staleHash) kPrepQuestionsAr,
  if (s.missingEssays) kPrepEssaysAr,
  if (s.missingImages > 0) imagesLabel(s),
  if (s.missingSecret) kPrepSecretAr,
];

const kResumePromptAr =
    'الامتحان كان شغّال قبل ما التطبيق يتقفل. دوس «كمّل الامتحان» عشان ترجع من مكان ما وقفت.';
const kElsewherePromptAr =
    'الامتحان مفتوح من موبايل تاني. لو اتقفل هناك، تقدر تفتحه من هنا.';
const kPrepQuestionsAr = 'الأسئلة';
const kPrepEssaysAr = 'الأسئلة المقالية';
const kPrepSecretAr = 'مفتاح دخول الطلاب';

String imagesLabel(PrepStatus s) =>
    'الصور (${s.totalImages - s.missingImages}/${s.totalImages})';

/// An exam the students take on their phones over the teacher's own Wi-Fi: one
/// button, for whatever comes next. First the exam comes down to this phone,
/// which needs the internet once; then, in the class, it is opened to the
/// students, and that needs none.
class PrepCard extends StatefulWidget {
  const PrepCard({
    super.key,
    required this.examId,
    required this.status,
    required this.prep,
    required this.lan,
    this.onPrepare,
    this.onStarted,
  });

  final String examId;
  final ExamStatus status;
  final ExamPrepService prep;
  final ExamServerCubit lan;

  /// Before the files are asked for: marks a draft ready, and sends what changed
  /// on this phone, because the files are made by the server.
  final Future<void> Function()? onPrepare;

  /// Called after the server started (the page opens the live control).
  final VoidCallback? onStarted;

  @override
  State<PrepCard> createState() => _PrepCardState();
}

class _PrepCardState extends State<PrepCard> {
  PrepStatus? _status;
  bool _busy = false;
  bool _tried = false;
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
        setState(() => _errors = const ['مقدرناش نعرف الامتحان جاهز ولا لأ.']);
      }
    }
  }

  Future<void> _prepare() async {
    setState(() {
      _busy = true;
      _errors = const [];
    });
    try {
      await widget.onPrepare?.call();
      final r = await widget.prep.prepare(widget.examId);
      if (!mounted) return;
      setState(() {
        _status = r.status;
        _errors = {for (final e in r.errors) prepErrorAr(e)}.toList();
      });
    } on Object catch (e) {
      if (mounted) setState(() => _errors = [prepErrorAr(e)]);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _tried = true;
        });
      }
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
            'فيه امتحان تاني مفتوح للطلاب دلوقتي. أنهيه الأول وبعدين افتح ده.',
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
    final open = widget.status != ExamStatus.draft && (s?.ready ?? false);
    final started =
        widget.status == ExamStatus.running ||
        widget.status == ExamStatus.paused;
    final (title, body) = switch (open) {
      true when _resumable => ('كمّل الامتحان', kResumePromptAr),
      true when started => ('الامتحان شغّال', kElsewherePromptAr),
      true => (
        'الامتحان جاهز',
        'افتحه وقت الحصة، ومش محتاج نت. الطلاب بيدخلوا من الواي فاي بتاعك.',
      ),
      false => (
        'جهّز الامتحان وإنت على النت',
        'بينزل على موبايلك مرة واحدة، وبعدها بيشتغل في السنتر من غير نت.',
      ),
    };
    return MdCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              MdIconTile(
                open ? Icons.wifi_tethering_rounded : Icons.download_rounded,
                section: MdSection.exam,
              ),
              const SizedBox(width: MdSpace.s3),
              Expanded(
                child: Text(
                  title,
                  style: MdType.titleL.copyWith(color: c.text, height: 1.3),
                ),
              ),
            ],
          ),
          const SizedBox(height: MdSpace.s3),
          Text(
            body,
            key: open && _resumable ? const Key('resumePrompt') : null,
            style: MdType.body.copyWith(color: c.textMuted),
          ),
          if (!open && s != null) ...[
            if (s.staleHash)
              Padding(
                padding: const EdgeInsetsDirectional.only(top: MdSpace.s2),
                child: Text(
                  'الامتحان اتعدّل بعد آخر مرة نزل فيها.',
                  key: const Key('prepStale'),
                  style: MdType.bodyS.copyWith(color: c.warn),
                ),
              ),
            if (_tried && !_busy && missingItems(s).isNotEmpty)
              FieldError('لسه ما نزلش: ${missingItems(s).join('، ')}'),
          ],
          for (final e in _errors) FieldError(e),
          if (open && s!.unavailableImages > 0)
            FieldError(
              'فيه صور ناقصة في الأسئلة (${s.unavailableImages}) ومش هتظهر للطلاب.',
            ),
          const SizedBox(height: MdSpace.s4),
          if (open)
            MdButton(
              key: const Key('startOnLan'),
              label: _resumable ? 'كمّل الامتحان' : 'افتح الدخول للطلاب',
              expand: true,
              loading: _busy,
              onPressed: _busy ? null : () => _start(context),
            )
          else
            MdButton(
              key: const Key('prepareNow'),
              label: 'جهّز الامتحان',
              expand: true,
              loading: _busy || s == null && _errors.isEmpty,
              onPressed: _busy ? null : _prepare,
            ),
        ],
      ),
    );
  }
}
