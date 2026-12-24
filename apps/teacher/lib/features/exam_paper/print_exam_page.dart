import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../app/permission_gate.dart';
import '../../core/count_label.dart';
import '../../data/repos/exam_files_repository.dart';
import '../exams/exam_routes.dart';
import 'answer_sheet_pdf.dart';
import 'exam_paper_kit.dart';
import 'load_paper_kit.dart';
import 'question_paper_pdf.dart';
import 'sheet_layout.dart';
import 'text_stamps.dart';

/// Hands a finished PDF to the phone: its print page, or its share sheet (WhatsApp, the copy shop's mail). Tests replace it.
typedef PdfOut = Future<void> Function(Uint8List pdf, String name);

Future<void> _systemPrint(Uint8List pdf, String name) =>
    Printing.layoutPdf(name: name, onLayout: (_) async => pdf);

Future<void> _systemShare(Uint8List pdf, String name) =>
    Printing.sharePdf(bytes: pdf, filename: '$name.pdf');

enum _Part { papers, sheets, key }

/// Prints an exam: the question papers, the answer sheets the camera reads, and the key. One choice at the top (how the
/// class gets the paper) decides all three, so they always fit each other. Needs `run_exams` (the questions are on the
/// page; fails closed).
class PrintExamPage extends StatefulWidget {
  const PrintExamPage({
    super.key,
    required this.examId,
    required this.load,
    required this.files,
    this.print = _systemPrint,
    this.share = _systemShare,
  });

  final String examId;
  final Future<ExamPaperKit> Function() load;
  final ExamFilesAccess files;
  final PdfOut print;
  final PdfOut share;

  @override
  State<PrintExamPage> createState() => _PrintExamPageState();
}

class _PrintExamPageState extends State<PrintExamPage> {
  final _stamps = TextStamps();
  ExamPaperKit? _kit;
  Object? _error;
  bool _started = false;
  PaperPlan _plan = PaperPlan.same;
  int _models = 2;
  bool _named = true;
  late bool _twoColumns;
  _Part? _busy;
  String? _progress;
  String? _failed;

  /// Pages in one copy, once it was laid out.
  int? _pages;
  int _count = 0;
  Map<String, pw.ImageProvider>? _images;

  Future<void> _start() async {
    _started = true;
    try {
      final kit = await widget.load();
      if (!mounted) return;
      setState(() {
        _error = null;
        _kit = kit;
        _plan = kit.plans.first;
        _named = kit.roster.isNotEmpty;
        // Short questions read well in half a page; an essay needs the whole line.
        _twoColumns =
            kit.file.questions.length >= 8 &&
            !kit.file.questions.any((q) => q.type == QuestionType.essay);
      });
      await _countPages();
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<Map<String, pw.ImageProvider>> _pictures() async {
    final ids = _kit!.imageIds;
    if (_images case final done?) return done;
    final bytes = ids.isEmpty
        ? const <String, Uint8List>{}
        : await widget.files.images(widget.examId, ExamFileSet.questions, ids);
    if (bytes.length < ids.length) {
      throw const ExamFileFetchError(404);
    }
    return _images = {
      for (final e in bytes.entries) e.key: pw.MemoryImage(e.value),
    };
  }

  Future<QuestionPaperLayout> _layout() async {
    final kit = _kit!;
    return QuestionPaperLayout(
      head: kit.paperHead(kit.papersTotal(_plan)),
      stamps: _stamps,
      images: await _pictures(),
      columns: _twoColumns ? 2 : 1,
    );
  }

  /// How many pages a copy takes: what the copy shop asks first.
  Future<void> _countPages() async {
    final mine = ++_count;
    setState(() => _pages = null);
    try {
      final layout = await _layout();
      final first = _kit!.papers(_plan, models: _models).firstOrNull;
      if (first == null) return;
      final pages = (await layout.pages(first)).length;
      if (mounted && mine == _count) setState(() => _pages = pages);
    } on Object {
      // The count is only a help; the reason shows when they print.
    }
  }

  Future<Uint8List> _build(_Part part) async {
    final kit = _kit!;
    void step(int done, int of) {
      if (mounted && of > 1) setState(() => _progress = '$done من $of');
    }

    switch (part) {
      case _Part.papers:
        final layout = await _layout();
        final papers = kit.papers(_plan, models: _models);
        final pages = <PaperPages>[];
        for (final (i, p) in papers.indexed) {
          pages.add(await layout.pages(p));
          step(i + 1, papers.length);
          // Lets the screen draw between two students.
          await Future<void>.delayed(Duration.zero);
        }
        return buildQuestionPapers(
          pages,
          title: kit.exam.title,
          evenPages: papers.length > 1,
        );
      case _Part.sheets:
        final size = kit.sizeOf(_plan, models: _models)!;
        final sheets = kit.answerSheets(
          _plan,
          size,
          named: _named,
          models: _models,
        );
        return buildAnswerSheets(
          sheets: sheets,
          size: size,
          head: kit.sheetHead,
          stamps: _stamps,
          onPage: (done) => step(done, sheets.length),
        );
      case _Part.key:
        final size = kit.sizeOf(_plan, models: _models)!;
        return buildAnswerSheets(
          sheets: kit.keys(_plan, size, models: _models),
          size: size,
          head: kit.sheetHead,
          stamps: _stamps,
        );
    }
  }

  Future<void> _run(_Part part, PdfOut out) async {
    if (_busy != null) return;
    setState(() {
      _busy = part;
      _progress = null;
      _failed = null;
    });
    final kit = _kit!;
    try {
      final pdf = await _build(part);
      if (!mounted) return;
      await out(
        pdf,
        [
          switch (part) {
            _Part.papers => 'امتحان',
            _Part.sheets => 'ورق إجابة',
            _Part.key => 'نموذج إجابة',
          },
          // A name the phone and the copy shop can both open.
          kit.exam.title
              .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
              .trim(),
        ].join(' '),
      );
    } on Object catch (e) {
      if (mounted) setState(() => _failed = examFilesErrorAr(e));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  void _choose(VoidCallback change) {
    setState(() {
      change();
      _failed = null;
    });
    _countPages();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const MdAppBar(title: 'طباعة الامتحان', section: MdSection.exam),
    body: PermissionGate(
      perm: kRunExams,
      child: Builder(
        builder: (context) {
          if (!_started) _start();
          if (_error != null) return PaperKitError(_error!, onRetry: _start);
          final kit = _kit;
          if (kit == null) {
            return const Center(child: CircularProgressIndicator());
          }
          return _body(context, kit);
        },
      ),
    ),
  );

  Widget _body(BuildContext context, ExamPaperKit kit) {
    final c = MdColors.of(context);
    final on = MdSection.exam.on;
    return ListView(
      padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s8),
      children: [
        MdBand(
          section: MdSection.exam,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(kit.exam.title, style: MdType.displayL.copyWith(color: on)),
              Text(
                [
                  questionsAr(kit.file.questions.length),
                  studentsAr(kit.roster.length),
                ].join('، '),
                key: const Key('printSummary'),
                style: MdType.body.copyWith(color: on),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.symmetric(
            horizontal: MdSpace.s4,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _heading(context, 'الورق هيتوزّع إزاي؟'),
              MdListGroup(
                children: [
                  for (final p in kit.plans)
                    MdListRow(
                      key: Key('plan:${p.name}'),
                      title: _planTitle(p),
                      subtitle: _planNote(p, kit),
                      leading: MdIconTile(
                        _planIcon(p),
                        section: MdSection.exam,
                        quiet: p != _plan,
                      ),
                      trailing: Icon(
                        p == _plan
                            ? Icons.radio_button_checked_rounded
                            : Icons.radio_button_off_rounded,
                        color: p == _plan ? c.exam : c.textMuted,
                      ),
                      onTap: _busy != null || p == _plan
                          ? null
                          : () => _choose(() => _plan = p),
                    ),
                ],
              ),
              if (_plan == PaperPlan.models) ...[
                const SizedBox(height: MdSpace.s3),
                Wrap(
                  spacing: MdSpace.s2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (var n = 2; n <= kit.models; n++)
                      MdChip(
                        key: Key('models:$n'),
                        label: n == 2 ? 'نموذجين' : '$n نماذج',
                        selected: n == _models,
                        onTap: () => _choose(() => _models = n),
                      ),
                  ],
                ),
              ],
              if (kit.models == 1 && examIsOpen(kit.exam))
                Padding(
                  padding: const EdgeInsetsDirectional.only(top: MdSpace.s2),
                  child: MdButton(
                    key: const Key('shuffleHint'),
                    label: 'عايز نماذج بترتيب مختلف؟',
                    kind: MdButtonKind.ghost,
                    dense: true,
                    onPressed: () =>
                        context.push<void>(examEditRoute(widget.examId)),
                  ),
                ),
              if (_plan == PaperPlan.each && kit.roster.isEmpty) ...[
                const SizedBox(height: MdSpace.s4),
                _note(
                  context,
                  'مفيش طلاب في المجموعة لسه، ومن غيرهم مفيش أسماء تتطبع.',
                ),
              ] else
                ..._cards(context, kit),
              if (_failed != null)
                Padding(
                  padding: const EdgeInsetsDirectional.only(top: MdSpace.s3),
                  child: Text(
                    _failed!,
                    key: const Key('printError'),
                    style: MdType.bodyStrong.copyWith(color: c.warn),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _heading(BuildContext context, String s) => Padding(
    padding: const EdgeInsetsDirectional.only(top: MdSpace.s5, bottom: 8),
    child: Text(
      s,
      style: MdType.titleM.copyWith(color: MdColors.of(context).text),
    ),
  );

  List<Widget> _cards(BuildContext context, ExamPaperKit kit) {
    final size = kit.sizeOf(_plan, models: _models);
    return [
      _heading(context, 'ورق الأسئلة'),
      _Card(
        part: _Part.papers,
        busy: _busy,
        progress: _progress,
        text: _papersText(kit),
        onPrint: () => _run(_Part.papers, widget.print),
        onShare: () => _run(_Part.papers, widget.share),
        children: [
          _Switch(
            keyName: 'twoColumns',
            label: 'عمودين في الصفحة',
            note: 'بيوفّر ورق',
            value: _twoColumns,
            onChanged: (v) => _choose(() => _twoColumns = v),
          ),
        ],
      ),
      _heading(context, 'ورقة الإجابة (بابل شيت)'),
      if (!kit.hasCircles)
        _note(
          context,
          'مفيش أسئلة اختياري في الامتحان ده، فالإجابة كلها في ورق الأسئلة.',
        )
      else if (size == null)
        _note(
          context,
          'الأسئلة أكتر من اللي ورقة إجابة واحدة تشيله (100 سؤال).',
        )
      else
        _Card(
          part: _Part.sheets,
          busy: _busy,
          progress: _progress,
          text: _sheetsText(kit, size),
          onPrint: () => _run(_Part.sheets, widget.print),
          onShare: () => _run(_Part.sheets, widget.share),
          children: [
            if (_plan != PaperPlan.each && kit.roster.isNotEmpty)
              _Switch(
                keyName: 'named',
                label: 'اسم كل طالب على ورقته',
                note: 'الكاميرا تعرفه لوحدها',
                value: _named,
                onChanged: (v) => _choose(() => _named = v),
              ),
          ],
        ),
      if (kit.hasCircles && size != null && _plan != PaperPlan.each) ...[
        _heading(context, 'نموذج الإجابة'),
        _Card(
          part: _Part.key,
          busy: _busy,
          progress: _progress,
          text: 'ورقة الإجابة والدواير الصح متظلّلة، لو حد هيصحّح بعينه.',
          onPrint: () => _run(_Part.key, widget.print),
          onShare: () => _run(_Part.key, widget.share),
        ),
      ],
    ];
  }

  Widget _note(BuildContext context, String s) => MdCard(
    child: Text(
      s,
      style: MdType.body.copyWith(color: MdColors.of(context).textMuted),
    ),
  );

  String _planTitle(PaperPlan p) => switch (p) {
    PaperPlan.same => 'نفس الورقة للكل',
    PaperPlan.models => 'نماذج مختلفة',
    PaperPlan.each => 'ورقة باسم كل طالب',
  };

  IconData _planIcon(PaperPlan p) => switch (p) {
    PaperPlan.same => Icons.content_copy_rounded,
    PaperPlan.models => Icons.shuffle_rounded,
    PaperPlan.each => Icons.badge_outlined,
  };

  String _planNote(PaperPlan p, ExamPaperKit kit) => switch (p) {
    PaperPlan.same => 'اطبع نسخة وصوّرها',
    PaperPlan.models => 'نفس الأسئلة بترتيب تاني في كل نموذج',
    PaperPlan.each =>
      kit.models == 0
          ? 'كل طالب ليه أسئلته'
          : kit.models == 1
          ? 'نفس الأسئلة، وعليها اسمه'
          : 'كل طالب بترتيب لوحده',
  };

  String _papersText(ExamPaperKit kit) {
    final n = kit.roster.length;
    final pages = _pages == null ? null : pagesAr(_pages!);
    return switch (_plan) {
      PaperPlan.same =>
        '${pages == null ? '' : 'النسخة $pages. '}اطبع واحدة وصوّرها ${n == 0 ? 'للكل' : timesAr(n)}.',
      PaperPlan.models =>
        '${pages == null ? '' : 'كل نموذج $pages. '}صوّر من كل نموذج ${copiesAr((n / _models).ceil())}.',
      PaperPlan.each =>
        pages == null
            ? 'ورقة لكل طالب.'
            : 'كل ورقة $pages، و${copiesAr(n)} باسم أصحابها.',
    };
  }

  String _sheetsText(ExamPaperKit kit, SheetSize size) {
    final n = kit.roster.length;
    final half = size == SheetSize.half;
    final each = _named || _plan == PaperPlan.each;
    return [
      'الطالب يظلّل عليها، وإنت تصحّح بكاميرا الموبايل.',
      if (each)
        half
            ? 'كل صفحة فيها ورقتين تتقص بالنص: ${pagesAr((n / 2).ceil())} لـ${studentsAr(n)}.'
            : '${pagesAr(n)} لـ${studentsAr(n)}.'
      else
        'اطبع نسخة وصوّرها${half ? '، وكل صفحة فيها ورقتين تتقص بالنص' : ''}. وقت التصحيح هتختار اسم كل طالب.',
    ].join(' ');
  }
}

/// Whether the exam's settings can still be changed.
bool examIsOpen(ExamRow e) =>
    e.status == ExamStatus.draft || e.status == ExamStatus.ready;

/// One thing to print: what it is, then print or send.
class _Card extends StatelessWidget {
  const _Card({
    required this.part,
    required this.busy,
    required this.progress,
    required this.text,
    required this.onPrint,
    required this.onShare,
    this.children = const [],
  });

  final _Part part;
  final _Part? busy;
  final String? progress;
  final String text;
  final VoidCallback onPrint;
  final VoidCallback onShare;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final mine = busy == part;
    return MdCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            text,
            key: Key('printText:${part.name}'),
            style: MdType.body.copyWith(color: c.text),
          ),
          ...children,
          const SizedBox(height: MdSpace.s3),
          if (mine)
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                ),
                const SizedBox(width: MdSpace.s3),
                Padding(
                  padding: const EdgeInsetsDirectional.symmetric(vertical: 14),
                  child: Text(
                    progress == null ? 'بنجهّز…' : 'بنجهّز $progress…',
                    style: MdType.bodyStrong.copyWith(color: c.text),
                  ),
                ),
              ],
            )
          else
            Row(
              spacing: MdSpace.s2,
              children: [
                Expanded(
                  child: MdButton(
                    key: Key('print:${part.name}'),
                    label: 'اطبع',
                    icon: Icons.print_outlined,
                    expand: true,
                    onPressed: busy == null ? onPrint : null,
                  ),
                ),
                Expanded(
                  child: MdButton(
                    key: Key('share:${part.name}'),
                    label: 'ابعت PDF',
                    icon: Icons.ios_share_rounded,
                    kind: MdButtonKind.secondary,
                    expand: true,
                    onPressed: busy == null ? onShare : null,
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _Switch extends StatelessWidget {
  const _Switch({
    required this.keyName,
    required this.label,
    required this.note,
    required this.value,
    required this.onChanged,
  });

  final String keyName;
  final String label;
  final String note;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return MergeSemantics(
      child: InkWell(
        onTap: () => onChanged(!value),
        child: Padding(
          padding: const EdgeInsetsDirectional.only(top: MdSpace.s2),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: MdType.bodyStrong.copyWith(color: c.text),
                    ),
                    Text(
                      note,
                      style: MdType.bodyS.copyWith(color: c.textMuted),
                    ),
                  ],
                ),
              ),
              Switch(key: Key(keyName), value: value, onChanged: onChanged),
            ],
          ),
        ),
      ),
    );
  }
}
