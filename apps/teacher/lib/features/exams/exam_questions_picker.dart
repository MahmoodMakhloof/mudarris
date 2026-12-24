import 'dart:math';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../data/repos/exam_files_repository.dart';
import '../../data/repos/exam_snapshot.dart';
import '../../data/repos/exams_repository.dart';
import '../../data/repos/question_bank_repository.dart';
import '../../data/repos/students_repository.dart' show normalizeArabic;
import '../question_bank/question_bank_routes.dart';
import '../question_bank/question_labels.dart';
import 'exam_routes.dart';
import 'result_labels.dart';

/// The text shown when the exam's earlier answer-key fixes (`exam.regrade`) would be
/// lost: a new `exam.set_questions` snapshot is copied from the bank again.
const kRegradeWarningAr = 'أي تصحيح قديم لمفتاح الإجابة هيتلغي';

final _marksFormat = RegExp(r'^\d{1,4}(\.\d{1,2})?$');

/// Chooses the bank questions of an exam, in order, with optional marks per
/// question and a bonus flag. Allowed only while the exam is draft or ready; needs
/// `create_exams` (fails closed).
class ExamQuestionsPicker extends StatelessWidget {
  const ExamQuestionsPicker({
    super.key,
    required this.exams,
    required this.bank,
    required this.examId,
    this.random,
    this.files,
  });

  /// The frozen snapshot's source (`GET /exams/:id/questions-url`); null without a
  /// network layer, where the device-local prefs are all there is.
  final ExamFilesAccess? files;

  final ExamsAccess exams;
  final QuestionBankAccess bank;
  final String examId;

  /// Picks the random questions; tests seed it.
  final Random? random;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const MdAppBar(title: 'أسئلة الامتحان', section: MdSection.exam),
      body: PermissionGate(
        perm: kCreateExamsPerm,
        child: _Picker(
          exams: exams,
          bank: bank,
          examId: examId,
          random: random ?? Random(),
          files: files,
        ),
      ),
    );
  }
}

class _Picker extends StatefulWidget {
  const _Picker({
    required this.exams,
    required this.bank,
    required this.examId,
    required this.random,
    required this.files,
  });

  final ExamFilesAccess? files;
  final ExamsAccess exams;
  final QuestionBankAccess bank;
  final String examId;
  final Random random;

  @override
  State<_Picker> createState() => _PickerState();
}

class _PickerState extends State<_Picker> {
  final _search = TextEditingController();
  final _randomCount = TextEditingController();
  final _marks = <String, TextEditingController>{};
  final _order = <String>[];
  final _bonus = <String>{};
  final _marksErrors = <String, String>{};
  String _query = '';
  String? _type;
  bool _loading = true;
  String? _loadError;
  ExamRow? _exam;
  bool _regraded = false;
  bool _unknownPicks = false;
  bool _busy = false;
  String? _saveError;
  String? _randomError;
  late final Stream<List<QuestionEntry>> _bank = widget.bank
      .watchQuestions()
      .asBroadcastStream();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    _randomCount.dispose();
    for (final c in _marks.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _marksOf(String id) =>
      _marks.putIfAbsent(id, () => TextEditingController());

  Future<void> _load() async {
    try {
      final entry = await widget.exams.watchOne(widget.examId).first;
      _exam = entry?.exam;
      final snap = await _fromSnapshot();
      if (snap != null) {
        // The server's frozen snapshot is the truth (any device, any reinstall).
        for (final p in snap.picks) {
          _order.add(p.bankQuestionId);
          final m = p.marks;
          if (m != null) _marksOf(p.bankQuestionId).text = markText(m);
          if (p.bonus) _bonus.add(p.bankQuestionId);
        }
        // A regrade sent from this device that the snapshot does not show yet
        // (still queued) must warn too.
        _regraded =
            snap.regraded ||
            await widget.exams.hasRegradeHistory(widget.examId);
        _unknownPicks = snap.unmapped > 0;
      } else {
        // Fallback: the file cannot be fetched (offline) or the exam has no snapshot
        // yet (a fresh draft), so only the picks and regrade flag this device
        // recorded in local_prefs are known.
        _regraded = await widget.exams.hasRegradeHistory(widget.examId);
        final picks = await widget.exams.picksOf(widget.examId);
        if (picks != null) {
          for (final p in picks) {
            _order.add(p.bankQuestionId);
            final m = p.marks;
            if (m != null) _marksOf(p.bankQuestionId).text = markText(m);
            if (p.bonus) _bonus.add(p.bankQuestionId);
          }
        }
        _unknownPicks = picks == null && (_exam?.questionCount ?? 0) > 0;
      }
    } on Object {
      if (mounted) setState(() => _loadError = 'مقدرناش نحمّل الامتحان');
      return;
    }
    if (mounted) setState(() => _loading = false);
  }

  /// The snapshot rebuilt as picks, or null when it cannot be had (no exam questions
  /// yet, no file access, or the fetch/verification failed).
  Future<SnapshotPicks?> _fromSnapshot() async {
    final files = widget.files;
    if (files == null || (_exam?.questionCount ?? 0) <= 0) return null;
    try {
      final file = await files.questions(widget.examId);
      final rows = await widget.bank.watchQuestions().first;
      return picksFromSnapshot(widget.examId, file, [
        for (final e in rows) e.question,
      ]);
    } on Object {
      return null;
    }
  }

  void _toggle(String id, bool on) {
    setState(() {
      if (on) {
        if (_order.length >= 300) {
          _saveError = 'على الأكتر 300 سؤال في الامتحان';
          return;
        }
        if (!_order.contains(id)) _order.add(id);
      } else {
        _order.remove(id);
        _bonus.remove(id);
        _marksErrors.remove(id);
      }
      _saveError = null;
    });
  }

  void _move(String id, int delta) {
    final i = _order.indexOf(id);
    final j = i + delta;
    if (i < 0 || j < 0 || j >= _order.length) return;
    setState(() {
      _order
        ..removeAt(i)
        ..insert(j, id);
    });
  }

  void _pickRandom(List<QuestionEntry> visible) {
    final n = int.tryParse(normalizeDigits(_randomCount.text.trim()));
    if (n == null || n < 1) {
      setState(() => _randomError = 'اكتب عدد أكبر من صفر');
      return;
    }
    final pool = [
      for (final e in visible)
        if (!_order.contains(e.question.id)) e.question.id,
    ]..shuffle(widget.random);
    setState(() {
      _randomError = null;
      _order.addAll(pool.take(min(n, 300 - _order.length)));
    });
  }

  /// Questions written for this exam come back already chosen, in the order they were written.
  Future<void> _write(List<QuestionEntry> bank) async {
    final before = {for (final e in bank) e.question.id};
    await context.push<void>(kNewBankQuestionRoute);
    if (!mounted) return;
    final now = await widget.bank.watchQuestions().first;
    if (!mounted) return;
    final fresh = [
      for (final e in now)
        if (!before.contains(e.question.id)) e.question,
    ]..sort((a, b) => a.id.compareTo(b.id));
    for (final q in fresh) {
      _toggle(q.id, true);
    }
  }

  Future<void> _save() async {
    if (_busy) return;
    _marksErrors.clear();
    final picks = <ExamQuestionPick>[];
    for (final id in _order) {
      final t = normalizeDigits(_marksOf(id).text.trim());
      Marks? marks;
      if (t.isNotEmpty) {
        if (!_marksFormat.hasMatch(t) || Marks.parse(t).hundredths <= 0) {
          _marksErrors[id] = 'الدرجة رقم أكبر من صفر لحد 9999.99';
        } else {
          marks = Marks.parse(t);
        }
      }
      picks.add(ExamQuestionPick(id, marks: marks, bonus: _bonus.contains(id)));
    }
    if (_marksErrors.isNotEmpty) {
      setState(() {});
      return;
    }
    setState(() {
      _busy = true;
      _saveError = null;
    });
    try {
      await widget.exams.setQuestions(widget.examId, picks);
      if (mounted && context.canPop()) context.pop();
    } on ExamLockedException {
      if (mounted) {
        setState(() => _saveError = 'الأسئلة مبتتغيّرش بعد ما الامتحان بدأ.');
      }
    } on Object {
      if (mounted) {
        setState(() => _saveError = 'متحفظش. جرّب تاني.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<QuestionEntry> _visible(List<QuestionEntry> all) {
    final q = normalizeArabic(_query);
    return [
      for (final e in all)
        if ((_type == null || e.question.type.wire == _type) &&
            (q.isEmpty || normalizeArabic(e.question.text ?? '').contains(q)))
          e,
    ];
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _loadError == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_loadError != null) {
      return Center(child: MdEmptyState(title: _loadError!));
    }
    final exam = _exam;
    if (exam == null) {
      return const Center(child: MdEmptyState(title: 'الامتحان مش موجود'));
    }
    final c = MdColors.of(context);
    if (!examEditable(exam.status.wire)) {
      return const Center(
        child: MdEmptyState(
          key: Key('questionsLocked'),
          title: 'الأسئلة مبتتغيّرش',
          body: 'الامتحان بدأ، فأسئلته ثابتة. تقدر تصلّح إجابة سؤال بدل كده.',
        ),
      );
    }
    return StreamBuilder<List<QuestionEntry>>(
      stream: _bank,
      builder: (context, snap) {
        if (snap.hasError) {
          return const Center(
            child: MdEmptyState(
              title: 'مقدرناش نحمّل البنك',
              body: 'جرّب تاني بعد شوية.',
            ),
          );
        }
        final all = snap.data;
        if (all == null) {
          return const Center(child: CircularProgressIndicator());
        }
        final byId = {for (final e in all) e.question.id: e.question};
        final visible = _visible(all);
        return Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsetsDirectional.all(MdSpace.s4),
                children: [
                  if (_regraded)
                    _banner(
                      kRegradeWarningAr,
                      c.warn,
                      key: const Key('regradeWarning'),
                    ),
                  if (_unknownPicks)
                    _banner(
                      'الموبايل ده مش عارف أسئلة الامتحان الحالية. '
                      'لو حفظت، اللي تختاره هنا هياخد مكانها.',
                      c.textMuted,
                      key: const Key('unknownPicks'),
                    ),
                  if (_order.isNotEmpty || all.isNotEmpty) ...[
                    Text(
                      'المختارة (${_order.length})',
                      style: MdType.titleM.copyWith(color: c.text),
                    ),
                    const SizedBox(height: MdSpace.s2),
                  ],
                  for (var i = 0; i < _order.length; i++)
                    _selectedRow(i, byId[_order[i]], c),
                  if (all.isEmpty)
                    MdEmptyState(
                      icon: Icons.edit_note_rounded,
                      section: MdSection.exam,
                      title: 'اكتب أسئلة الامتحان',
                      body:
                          'هتفضل في بنك الأسئلة عندك، وتختار منها لأي امتحان بعده.',
                      action: MdButton(
                        key: const Key('writeQuestion'),
                        label: 'اكتب أول سؤال',
                        onPressed: () => _write(all),
                      ),
                    )
                  else
                    ..._bankRows(c, all, visible),
                ],
              ),
            ),
            if (_saveError != null)
              Padding(
                padding: const EdgeInsetsDirectional.symmetric(
                  horizontal: MdSpace.s4,
                ),
                child: Text(
                  _saveError!,
                  style: MdType.bodyS.copyWith(color: c.warn),
                ),
              ),
            if (all.isNotEmpty || _order.isNotEmpty)
              SafeArea(
                child: Padding(
                  padding: const EdgeInsetsDirectional.all(MdSpace.s4),
                  child: MdButton(
                    key: const Key('saveQuestions'),
                    label: 'حفظ الأسئلة (${_order.length})',
                    expand: true,
                    onPressed: _busy ? null : _save,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  List<Widget> _bankRows(
    MdColors c,
    List<QuestionEntry> all,
    List<QuestionEntry> visible,
  ) => [
    const SizedBox(height: MdSpace.s3),
    MdButton(
      key: const Key('writeQuestion'),
      label: 'اكتب سؤال جديد',
      icon: Icons.add_rounded,
      kind: MdButtonKind.secondary,
      expand: true,
      onPressed: () => _write(all),
    ),
    const SizedBox(height: MdSpace.s5),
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
          key: const Key('type:all'),
          label: const Text('الكل'),
          selected: _type == null,
          onSelected: (_) => setState(() => _type = null),
        ),
        for (final t in kQuestionTypeLabels.entries)
          ChoiceChip(
            key: Key('type:${t.key}'),
            label: Text(t.value),
            selected: _type == t.key,
            onSelected: (_) => setState(() => _type = t.key),
          ),
      ],
    ),
    const SizedBox(height: MdSpace.s3),
    Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: MdTextField(
            key: const Key('randomCount'),
            label: 'اختيار عشوائي من القايمة (العدد)',
            controller: _randomCount,
            error: _randomError,
            keyboardType: TextInputType.number,
          ),
        ),
        const SizedBox(width: MdSpace.s2),
        MdButton(
          key: const Key('randomPick'),
          label: 'اختيار',
          kind: MdButtonKind.secondary,
          onPressed: () => _pickRandom(visible),
        ),
      ],
    ),
    const SizedBox(height: MdSpace.s2),
    if (visible.isEmpty) const MdEmptyState(title: 'مفيش أسئلة كده'),
    if (visible.isNotEmpty)
      MdListGroup(
        children: [
          for (final e in visible)
            Material(
              type: MaterialType.transparency,
              child: ListTile(
                contentPadding: const EdgeInsetsDirectional.fromSTEB(
                  6,
                  2,
                  16,
                  2,
                ),
                horizontalTitleGap: MdSpace.s1,
                leading: Checkbox(
                  key: Key('pick:${e.question.id}'),
                  value: _order.contains(e.question.id),
                  onChanged: (v) => _toggle(e.question.id, v ?? false),
                ),
                title: MdReadText(
                  e.question.text ?? 'سؤال بصورة',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: MdType.bodyStrong.copyWith(color: c.text),
                ),
                subtitle: Text(
                  '${questionTypeLabel(e.question.type)} · '
                  '${markText(e.question.defaultMarks)}',
                  style: MdType.bodyS.copyWith(color: c.textMuted),
                ),
                onTap: () =>
                    _toggle(e.question.id, !_order.contains(e.question.id)),
              ),
            ),
        ],
      ),
  ];

  Widget _banner(String text, Color color, {required Key key}) => Padding(
    padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s3),
    child: Text(
      text,
      key: key,
      style: MdType.bodyS.copyWith(color: color),
    ),
  );

  Widget _selectedRow(int index, QuestionRow? q, MdColors c) {
    final id = _order[index];
    return Padding(
      padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
      child: MdCard(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(
                  '${index + 1}',
                  style: MdType.titleL.copyWith(
                    color: c.ink(MdSection.exam.color),
                  ),
                ),
                const SizedBox(width: MdSpace.s3),
                Expanded(
                  child: MdReadText(
                    q == null
                        ? 'سؤال مش موجود في البنك'
                        : (q.text ?? 'سؤال بصورة'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: MdType.bodyStrong.copyWith(color: c.text),
                  ),
                ),
                IconButton(
                  key: Key('up:$id'),
                  icon: const Icon(Icons.arrow_upward),
                  tooltip: 'رفع',
                  onPressed: index == 0 ? null : () => _move(id, -1),
                ),
                IconButton(
                  key: Key('down:$id'),
                  icon: const Icon(Icons.arrow_downward),
                  tooltip: 'خفض',
                  onPressed: index == _order.length - 1
                      ? null
                      : () => _move(id, 1),
                ),
                IconButton(
                  key: Key('remove:$id'),
                  icon: const Icon(Icons.close),
                  tooltip: 'إزالة',
                  onPressed: () => _toggle(id, false),
                ),
              ],
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: MdTextField(
                    key: Key('marks:$id'),
                    label: q == null
                        ? 'الدرجة'
                        : 'الدرجة (فاضي = ${markText(q.defaultMarks)})',
                    controller: _marksOf(id),
                    error: _marksErrors[id],
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                  ),
                ),
                const SizedBox(width: MdSpace.s2),
                Column(
                  children: [
                    Text(
                      'بونص',
                      style: MdType.bodyS.copyWith(color: c.textMuted),
                    ),
                    Switch(
                      key: Key('bonus:$id'),
                      value: _bonus.contains(id),
                      onChanged: (v) => setState(() {
                        if (v) {
                          _bonus.add(id);
                        } else {
                          _bonus.remove(id);
                        }
                      }),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
