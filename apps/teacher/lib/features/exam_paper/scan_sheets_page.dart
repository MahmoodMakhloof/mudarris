import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../core/count_label.dart';
import '../../data/repos/exam_results_repository.dart';
import '../../data/repos/students_repository.dart';
import '../exams/exam_routes.dart';
import '../exams/paper_sheet.dart';
import '../exams/result_labels.dart';
import 'exam_paper_kit.dart';
import 'load_paper_kit.dart';
import 'sheet_camera.dart';
import 'sheet_photo.dart';
import 'sheet_scan_cubit.dart';

String scanHintAr(ScanHint h) => switch (h) {
  ScanHint.looking => 'وجّه الكاميرا على ورقة الإجابة كلها',
  ScanHint.reading => 'ثبّت إيدك…',
  ScanHint.corners => 'خلّي الأربع مربعات السودة باينين',
  ScanHint.light => 'النور ضعيف. شغّل الكشاف أو قرّب من النور',
  ScanHint.notSheet => 'ده مش كود ورقة إجابة',
  ScanHint.otherExam => 'الورقة دي من امتحان تاني',
  ScanHint.oldPrint => 'الورقة دي مطبوعة قبل ما الامتحان يتعدّل',
  ScanHint.online => 'الطالب ده حلّ من الموبايل',
};

/// Marks a stack of answer sheets by camera: the phone is held over one sheet after the other, and each is saved by itself
/// with the student's mark on the screen. Needs `grade_exams` (fails closed: the camera is not opened without it).
class ScanSheetsPage extends StatefulWidget {
  const ScanSheetsPage({
    super.key,
    required this.load,
    required this.results,
    required this.camera,
    this.read = scanPhoto,
  });

  final Future<ExamPaperKit> Function() load;
  final ExamResultsAccess results;
  final SheetCameraFactory camera;
  final ReadPhoto read;

  @override
  State<ScanSheetsPage> createState() => _ScanSheetsPageState();
}

class _ScanSheetsPageState extends State<ScanSheetsPage> {
  SheetCamera? _camera;
  SheetScanCubit? _cubit;
  Object? _error;
  bool _started = false;

  /// The exam has no question the camera could mark.
  bool _nothing = false;

  Future<void> _start() async {
    _started = true;
    try {
      final kit = await widget.load();
      if (!mounted) return;
      if (!kit.hasCircles) return setState(() => _nothing = true);
      final camera = widget.camera();
      setState(() {
        _error = null;
        _camera = camera;
        _cubit = SheetScanCubit(
          kit: kit,
          results: widget.results,
          shots: camera.shots,
          read: widget.read,
        );
      });
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  void dispose() {
    _cubit?.close();
    _camera?.dispose();
    super.dispose();
  }

  Future<void> _check(BuildContext context, SheetToCheck sheet) async {
    final cubit = _cubit!;
    final done = await showModalBottomSheet<bool>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: MdColors.of(context).scrim,
      builder: (_) => _CheckSheet(
        sheet: sheet,
        kit: cubit.kit,
        done: cubit.state.done,
        online: cubit.state.online,
        onSave: cubit.settle,
      ),
    );
    if (done != true) cubit.skip();
  }

  @override
  Widget build(BuildContext context) {
    final camera = _camera;
    return Scaffold(
      appBar: MdAppBar(
        title: 'تصحيح بالكاميرا',
        section: MdSection.exam,
        actions: [
          if (camera != null)
            MdHeaderButton(
              key: const Key('light'),
              icon: Icons.flashlight_on_outlined,
              tooltip: 'الكشاف',
              onTap: camera.toggleLight,
            ),
        ],
      ),
      body: PermissionGate(
        perm: kGradeExams,
        child: Builder(
          builder: (context) {
            // The camera is opened only once the gate lets the page in.
            if (!_started) _start();
            final cubit = _cubit;
            if (_error != null) {
              return PaperKitError(_error!, onRetry: _start);
            }
            if (_nothing) {
              return const Center(
                child: MdEmptyState(
                  key: Key('noCircles'),
                  icon: Icons.edit_note_rounded,
                  section: MdSection.exam,
                  title: 'مفيش أسئلة اختياري هنا',
                  body:
                      'الكاميرا بتصحّح الاختياري بس. صحّح الامتحان ده ورقة ورقة.',
                ),
              );
            }
            if (cubit == null || camera == null) {
              return const Center(child: CircularProgressIndicator());
            }
            return BlocConsumer<SheetScanCubit, SheetScanState>(
              bloc: cubit,
              listenWhen: (a, b) =>
                  a.check != b.check || a.saved != b.saved || b.failed,
              listener: (context, s) {
                if (s.failed) {
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                    const SnackBar(content: Text('متسجّلتش. جرّب تاني.')),
                  );
                } else if (s.check != null) {
                  HapticFeedback.heavyImpact();
                  _check(context, s.check!);
                } else if (s.saved.isNotEmpty) {
                  HapticFeedback.mediumImpact();
                  SystemSound.play(SystemSoundType.click);
                }
              },
              builder: (context, s) => Column(
                children: [
                  Expanded(
                    child: _View(camera: camera, state: s),
                  ),
                  _Panel(kit: cubit.kit, state: s),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// The camera with the outline of a page over it and one line saying what to do.
class _View extends StatelessWidget {
  const _View({required this.camera, required this.state});

  final SheetCamera camera;
  final SheetScanState state;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final hint = state.hint;
    final trouble = hint != ScanHint.looking && hint != ScanHint.reading;
    return ColoredBox(
      color: MdPalette.ink,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ClipRect(child: camera.preview(context)),
          IgnorePointer(
            child: CustomPaint(
              painter: _PageOutline(
                hint == ScanHint.reading
                    ? MdPalette.greenLight
                    : MdPalette.paper,
              ),
            ),
          ),
          PositionedDirectional(
            start: MdSpace.s4,
            end: MdSpace.s4,
            bottom: MdSpace.s3,
            child: Center(
              child: Semantics(
                liveRegion: true,
                child: Container(
                  key: const Key('scanHint'),
                  padding: const EdgeInsetsDirectional.symmetric(
                    horizontal: MdSpace.s4,
                    vertical: MdSpace.s2,
                  ),
                  decoration: BoxDecoration(
                    color: trouble ? c.cautionFill : MdPalette.ink,
                    borderRadius: BorderRadius.circular(MdRadius.pill),
                  ),
                  child: Text(
                    scanHintAr(hint),
                    textAlign: TextAlign.center,
                    style: MdType.bodyStrong.copyWith(
                      color: trouble ? c.onCautionFill : MdPalette.paper,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Four corners in the shape of a page.
class _PageOutline extends CustomPainter {
  _PageOutline(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    var h = size.height * 0.88;
    var w = h / 1.41;
    if (w > size.width * 0.9) {
      w = size.width * 0.9;
      h = w * 1.41;
    }
    final box = Rect.fromCenter(
      center: size.center(Offset.zero),
      width: w,
      height: h,
    );
    const arm = 30.0;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final (corner, dx, dy) in [
      (box.topLeft, 1.0, 1.0),
      (box.topRight, -1.0, 1.0),
      (box.bottomRight, -1.0, -1.0),
      (box.bottomLeft, 1.0, -1.0),
    ]) {
      canvas.drawPath(
        Path()
          ..moveTo(corner.dx + arm * dx, corner.dy)
          ..lineTo(corner.dx, corner.dy)
          ..lineTo(corner.dx, corner.dy + arm * dy),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_PageOutline old) => old.color != color;
}

/// How far the stack is, and the last sheets with their marks.
class _Panel extends StatelessWidget {
  const _Panel({required this.kit, required this.state});

  final ExamPaperKit kit;
  final SheetScanState state;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final names = {for (final s in kit.roster) s.id: s.name};
    final done = kit.roster.where((s) => state.done.contains(s.id)).length;
    final all = kit.roster.length;
    final last = state.saved.take(2).toList();
    return Material(
      color: c.surface,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      done >= all && all > 0
                          ? 'الورق كله اتصحّح'
                          : 'اتصحّح $done من $all',
                      key: const Key('scanProgress'),
                      style: MdType.titleM.copyWith(color: c.text),
                    ),
                  ),
                  if (state.saved.isNotEmpty || done >= all)
                    MdButton(
                      key: const Key('scanDone'),
                      label: 'خلّصت',
                      dense: true,
                      onPressed: () => context.pop(),
                    ),
                ],
              ),
              const SizedBox(height: MdSpace.s2),
              MdProgressBar(
                value: all == 0 ? 0 : done / all,
                color: c.exam,
                track: c.examSoft,
                height: 10,
              ),
              for (final (i, s) in last.indexed)
                InkWell(
                  key: Key('saved:${s.studentId}'),
                  onTap: () => context.push<void>(
                    examPaperSheetRoute(kit.exam.id, s.studentId),
                  ),
                  child: Padding(
                    padding: const EdgeInsetsDirectional.only(top: MdSpace.s3),
                    child: Row(
                      children: [
                        Icon(
                          Icons.check_circle_rounded,
                          color: i == 0 ? c.ok : c.textMuted,
                        ),
                        const SizedBox(width: MdSpace.s2),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                names[s.studentId] ?? kUnknownStudentAr,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: (i == 0 ? MdType.titleM : MdType.body)
                                    .copyWith(color: c.text),
                              ),
                              if (i == 0 && (s.again || kit.byHand))
                                Text(
                                  kit.byHand
                                      ? 'دي درجة الاختياري. دوس تكمّل الباقي.'
                                      : 'كانت متسجّلة، واتحدّثت.',
                                  style: MdType.caption.copyWith(
                                    color: c.textMuted,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: MdSpace.s2),
                        Text(
                          '${markText(s.mark.earned)}/${markText(s.mark.of)}',
                          textDirection: TextDirection.ltr,
                          style: (i == 0 ? MdType.titleL : MdType.titleM)
                              .copyWith(color: i == 0 ? c.text : c.textMuted),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The rows the camera is not sure of, each with its picture, and whose sheet it is when it has no name.
class _CheckSheet extends StatefulWidget {
  const _CheckSheet({
    required this.sheet,
    required this.kit,
    required this.done,
    required this.online,
    required this.onSave,
  });

  final SheetToCheck sheet;
  final ExamPaperKit kit;
  final Set<String> done;
  final Set<String> online;
  final Future<bool> Function(String studentId, Map<int, int?> chosen) onSave;

  @override
  State<_CheckSheet> createState() => _CheckSheetState();
}

class _CheckSheetState extends State<_CheckSheet> {
  late String? _student = widget.sheet.studentId;
  final _search = TextEditingController();

  /// The settled rows; a light mark starts as what it looks like, two circles start open.
  late final Map<int, int?> _chosen = {
    for (final i in widget.sheet.doubtful)
      if (widget.sheet.reading[i] case final r
          when r.picked != null && r.ink.where((v) => v > 0.2).length < 2)
        i: r.picked,
  };
  bool _busy = false;
  bool _failed = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    final saved = await widget.onSave(_student!, _chosen);
    if (!mounted) return;
    if (saved) return Navigator.of(context).pop(true);
    setState(() {
      _busy = false;
      _failed = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final doubtful = widget.sheet.doubtful;
    final open = doubtful.where((i) => !_chosen.containsKey(i)).length;
    final ready = _student != null && open == 0 && !_busy;
    final name = [
      for (final s in widget.kit.roster)
        if (s.id == _student) s.name,
    ].firstOrNull;
    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.88,
      ),
      padding: EdgeInsetsDirectional.only(
        bottom: MediaQuery.viewInsetsOf(context).bottom,
      ),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(MdRadius.sheet),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsetsDirectional.fromSTEB(16, 20, 16, 8),
                children: [
                  Text(
                    name ?? 'ورقة مين؟',
                    key: const Key('checkTitle'),
                    style: MdType.headline.copyWith(color: c.text),
                  ),
                  if (doubtful.isNotEmpty) ...[
                    Text(
                      doubtful.length == 1
                          ? 'سؤال واحد محتاج عينك عليه.'
                          : '${questionsAr(doubtful.length)} محتاجين عينك عليهم.',
                      style: MdType.body.copyWith(color: c.textMuted),
                    ),
                    for (final i in doubtful) _row(context, i),
                  ],
                  if (widget.sheet.studentId == null) ..._names(context),
                ],
              ),
            ),
            if (_failed)
              Padding(
                padding: const EdgeInsetsDirectional.symmetric(
                  horizontal: MdSpace.s4,
                ),
                child: Text(
                  'متسجّلتش. جرّب تاني.',
                  key: const Key('checkError'),
                  style: MdType.bodyStrong.copyWith(color: c.warn),
                ),
              ),
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 16),
              child: MdButton(
                key: const Key('checkSave'),
                label: _student == null
                    ? 'اختار الاسم'
                    : open > 0
                    ? 'فاضل $open'
                    : 'سجّل الورقة',
                expand: true,
                onPressed: ready ? _save : null,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, int i) {
    final c = MdColors.of(context);
    final q = widget.sheet.questionOf(i);
    final strip = widget.sheet.strips[i];
    final letters = widget.kit.ltr ? kLatinOptionLetters : kOptionLetters;
    final chosen = _chosen.containsKey(i);
    return Padding(
      key: Key('doubt:$i'),
      padding: const EdgeInsetsDirectional.only(top: MdSpace.s4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'سؤال ${q.number}',
            style: MdType.titleM.copyWith(color: c.text),
          ),
          if (strip != null)
            Padding(
              padding: const EdgeInsetsDirectional.symmetric(
                vertical: MdSpace.s2,
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(MdRadius.sm),
                child: Image.memory(
                  strip,
                  height: 56,
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                ),
              ),
            ),
          Wrap(
            spacing: MdSpace.s2,
            runSpacing: MdSpace.s2,
            children: [
              for (var o = 0; o < q.optionCount; o++)
                MdChip(
                  key: Key('doubt:$i:$o'),
                  label: letters[o],
                  selected: chosen && _chosen[i] == o,
                  onTap: () => setState(() => _chosen[i] = o),
                ),
              MdChip(
                key: Key('doubt:$i:none'),
                label: 'فاضي أو أكتر من واحدة',
                selected: chosen && _chosen[i] == null,
                onTap: () => setState(() => _chosen[i] = null),
              ),
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> _names(BuildContext context) {
    final words = _search.text;
    final list =
        [
          for (final s in widget.kit.roster)
            if (!widget.online.contains(s.id) && studentMatches(s, words)) s,
        ]..sort((a, b) {
          // The ones still without a paper first.
          final x = widget.done.contains(a.id) ? 1 : 0;
          final y = widget.done.contains(b.id) ? 1 : 0;
          return x != y ? x - y : a.name.compareTo(b.name);
        });
    return [
      const SizedBox(height: MdSpace.s4),
      MdTextField(
        key: const Key('checkSearch'),
        label: 'اسم الطالب',
        controller: _search,
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: MdSpace.s2),
      MdListGroup(
        children: [
          for (final s in list)
            MdListRow(
              key: Key('checkName:${s.id}'),
              title: s.name,
              trailing: s.id == _student
                  ? Icon(
                      Icons.radio_button_checked_rounded,
                      color: MdColors.of(context).exam,
                    )
                  : widget.done.contains(s.id)
                  ? const MdPill(label: 'ليه ورقة', tone: MdPillTone.ok)
                  : null,
              onTap: () => setState(() => _student = s.id),
            ),
        ],
      ),
    ];
  }
}
