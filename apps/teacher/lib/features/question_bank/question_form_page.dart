import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../core/egypt_defaults.dart';
import '../../core/pick_sheets.dart';
import '../../data/repos/profile_repository.dart';
import '../../data/repos/question_bank_repository.dart';
import '../settings/settings_widgets.dart';
import 'accepted_answers.dart';
import 'bank_image_picker.dart';
import 'question_labels.dart';

/// Creates a bank question, or edits [questionId] (read from the local table).
/// [lessonId] prefills a new question with the lesson's subject, grade and term.
/// Needs `create_exams`; fails closed.
class QuestionFormPage extends StatefulWidget {
  const QuestionFormPage({
    super.key,
    required this.bank,
    this.profile,
    this.questionId,
    this.lessonId,
    this.picker,
  });

  final QuestionBankAccess bank;

  /// Supplies the default subject (the teacher's first one).
  final ProfileAccess? profile;
  final String? questionId;
  final String? lessonId;

  /// The image chooser; the gallery when null.
  final BankImagePicker? picker;

  @override
  State<QuestionFormPage> createState() => _QuestionFormPageState();
}

class _QuestionFormPageState extends State<QuestionFormPage> {
  QuestionRow? _question;
  List<LessonRow> _lessons = const [];
  LessonRow? _lesson;
  String _defaultSubject = '';
  String? _defaultStage;
  String? _defaultGrade;
  bool _ready = false;
  bool _missing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      _lessons = [
        for (final e in await widget.bank.watchLessons().first) e.lesson,
      ];
    } on Object {
      _lessons = const [];
    }
    final qid = widget.questionId;
    if (qid != null) {
      try {
        final all = await widget.bank.watchQuestions().first;
        final hit = all.where((e) => e.question.id == qid);
        if (hit.isEmpty) {
          if (mounted) setState(() => _missing = true);
          return;
        }
        _question = hit.first.question;
      } on Object {
        if (mounted) setState(() => _missing = true);
        return;
      }
    } else {
      final lid = widget.lessonId;
      for (final l in _lessons) {
        if (l.id == lid) _lesson = l;
      }
      final p = widget.profile;
      if (p != null && _lesson == null) {
        try {
          final row = await p.watch().first;
          final subjects = row?.subjects ?? const <String>[];
          if (subjects.isNotEmpty) _defaultSubject = subjects.first;
          // A teacher of one stage, or of one grade, is not asked which.
          final grades = row?.gradesTaught ?? const <String>[];
          final stages = {for (final g in grades) EgyptDefaults.stageOf(g)};
          if (stages.length == 1) _defaultStage = stages.single;
          if (grades.length == 1) _defaultGrade = grades.single;
        } on Object {
          // No default subject: the field starts empty.
        }
      }
    }
    if (mounted) setState(() => _ready = true);
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.questionId != null;
    return Scaffold(
      appBar: MdAppBar(
        title: editing ? 'تعديل سؤال' : 'سؤال جديد',
        section: MdSection.exam,
      ),
      body: PermissionGate(
        perm: kCreateExams,
        child: _missing
            ? const Center(child: MdEmptyState(title: 'السؤال مش موجود'))
            : !_ready
            ? const Center(child: CircularProgressIndicator())
            : _QuestionForm(
                bank: widget.bank,
                question: _question,
                lessons: _lessons,
                lesson: _lesson,
                defaultSubject: _defaultSubject,
                defaultStage: _defaultStage,
                defaultGrade: _defaultGrade,
                picker: widget.picker ?? pickBankImageFromGallery,
              ),
      ),
    );
  }
}

class _QuestionForm extends StatefulWidget {
  const _QuestionForm({
    required this.bank,
    required this.question,
    required this.lessons,
    required this.lesson,
    required this.defaultSubject,
    required this.defaultStage,
    required this.defaultGrade,
    required this.picker,
  });

  final QuestionBankAccess bank;
  final QuestionRow? question;
  final List<LessonRow> lessons;
  final LessonRow? lesson;
  final String defaultSubject;
  final String? defaultStage;
  final String? defaultGrade;
  final BankImagePicker picker;

  @override
  State<_QuestionForm> createState() => _QuestionFormState();
}

class _QuestionFormState extends State<_QuestionForm> {
  late final _subject = TextEditingController(
    text:
        widget.question?.subject ??
        widget.lesson?.subject ??
        widget.defaultSubject,
  );
  late final _text = TextEditingController(text: widget.question?.text ?? '');
  late final _explanation = TextEditingController(
    text: widget.question?.explanation ?? '',
  );
  late final _accepted = TextEditingController(
    text: widget.question?.acceptedAnswers?.join('\n') ?? '',
  );
  late final _tags = TextEditingController(
    text: widget.question?.tags.join('، ') ?? '',
  );
  late final _marks = TextEditingController(
    text: _marksText(widget.question?.defaultMarks ?? const Marks(100)),
  );
  late final List<TextEditingController> _options = [
    for (final o in _initialOptions()) TextEditingController(text: o),
  ];

  late String _type = _knownType(widget.question?.type.wire);
  late String? _stage =
      widget.question?.stage.wire ??
      widget.lesson?.stage.wire ??
      widget.defaultStage;
  late String? _grade = widget.question != null
      ? widget.question!.gradeYear
      : widget.lesson?.gradeYear ?? widget.defaultGrade;

  /// Asked up front only when it cannot be known; otherwise it is folded with the rest.
  late final bool _askStage = _stage == null;
  bool _more = false;
  final _scroll = ScrollController();
  late String? _term = widget.question != null
      ? widget.question!.term?.wire
      : widget.lesson?.term?.wire;
  late String? _lessonId = widget.question != null
      ? widget.question!.lessonId
      : widget.lesson?.id;
  late String _difficulty = widget.question?.difficulty?.wire ?? 'medium';
  late bool _inImage = widget.question?.optionsInImage ?? false;
  late final List<int> _correct = [...?widget.question?.correctOptions];
  late String? _imageId = widget.question?.imageId;
  late String? _explanationImageId = widget.question?.explanationImageId;
  Uint8List? _imageBytes;
  Uint8List? _explanationImageBytes;

  final _errors = <String, String>{};
  String? _formError;
  String? _imageError;
  bool _uploading = false;
  bool _saving = false;

  static String _knownType(String? wire) =>
      kQuestionTypeLabels.containsKey(wire) ? wire! : 'mcq';

  static String _marksText(Marks m) => m
      .toWire()
      .replaceAll(RegExp(r'\.00$'), '')
      .replaceAll(RegExp(r'(\.\d)0$'), r'$1');

  List<String> _initialOptions() {
    final q = widget.question;
    if (q != null && (q.options?.isNotEmpty ?? false)) return q.options!;
    final n = q?.optionCount ?? 4;
    return List.filled(n, '');
  }

  @override
  void dispose() {
    for (final c in [
      _subject,
      _text,
      _explanation,
      _accepted,
      _tags,
      _marks,
      ..._options,
    ]) {
      c.dispose();
    }
    _scroll.dispose();
    super.dispose();
  }

  void _addOption() {
    if (_options.length >= 6) return;
    setState(() => _options.add(TextEditingController()));
  }

  void _removeOption(int i) {
    if (_options.length <= 2) return;
    setState(() {
      _options.removeAt(i).dispose();
      _correct
        ..remove(i)
        ..replaceRange(0, _correct.length, [
          for (final c in _correct) c > i ? c - 1 : c,
        ]);
    });
  }

  void _toggleCorrect(int i) => setState(() {
    if (!_correct.remove(i)) _correct.add(i);
  });

  Future<void> _pick({required bool explanation}) async {
    PickedBankImage? picked;
    try {
      picked = await widget.picker();
    } on Object {
      picked = null;
    }
    if (picked == null || !mounted) return;
    setState(() {
      _uploading = true;
      _imageError = null;
    });
    try {
      final id = await widget.bank.uploadImage(
        picked.bytes,
        picked.contentType,
      );
      if (!mounted) return;
      setState(() {
        if (explanation) {
          _explanationImageId = id;
          _explanationImageBytes = picked!.bytes;
        } else {
          _imageId = id;
          _imageBytes = picked!.bytes;
        }
      });
    } on Object {
      if (mounted) {
        setState(
          () => _imageError = 'الصورة ماترفعتش. اتأكد من النت وجرّب تاني.',
        );
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Marks? _parseMarks() {
    final t = normalizeDigits(
      _marks.text,
    ).replaceAll('٫', '.').replaceAll(',', '.').trim();
    if (!RegExp(r'^\d{1,4}(\.\d{1,2})?$').hasMatch(t)) return null;
    final m = Marks.parse(t);
    return m.hundredths > 0 ? m : null;
  }

  List<String>? _parseTags() {
    final tags = [
      for (final t in _tags.text.split(RegExp(r'[,،;\n]')))
        if (t.trim().isNotEmpty) t.trim(),
    ];
    if (tags.length > 20 || tags.any((t) => t.length > 40)) return null;
    return tags;
  }

  /// Ready for the next question: what changes is emptied, what stays the same (subject, stage, lesson, type, marks) is
  /// kept.
  void _startNext() {
    setState(() {
      for (final c in [_text, _explanation, _accepted, ..._options]) {
        c.clear();
      }
      while (_options.length > 4) {
        _options.removeLast().dispose();
      }
      while (_options.length < 4) {
        _options.add(TextEditingController());
      }
      _correct.clear();
      _inImage = false;
      _imageId = _explanationImageId = null;
      _imageBytes = _explanationImageBytes = null;
      _more = false;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  /// A box left empty is a choice the question does not have: with two written, it goes by itself.
  void _dropEmptyOptions() {
    if (_type != 'mcq' || _inImage) return;
    bool empty(int i) => _options[i].text.trim().isEmpty;
    final all = List.generate(_options.length, (i) => i);
    if (all.where((i) => !empty(i)).length < 2) return;
    for (final i in all.reversed) {
      if (empty(i) && !_correct.contains(i)) _removeOption(i);
    }
  }

  Future<void> _save({bool next = false}) async {
    _errors.clear();
    _dropEmptyOptions();
    final subject = _subject.text.trim();
    final text = _text.text.trim();
    if (_stage == null) _errors['stage'] = 'اختار المرحلة';
    if (subject.isEmpty) _errors['subject'] = 'اكتب المادة';
    if (subject.length > 100) _errors['subject'] = 'اسم المادة طويل جدًا';
    if (text.isEmpty && _imageId == null) {
      _errors['text'] = 'اكتب نص السؤال أو ضيف صورة';
    }
    if (text.length > 5000) _errors['text'] = 'النص طويل جدًا';
    final explanation = _explanation.text.trim();
    if (explanation.length > 5000) _errors['explanation'] = 'الشرح طويل جدًا';
    final marks = _parseMarks();
    if (marks == null || marks.hundredths > 999999) {
      _errors['marks'] = 'الدرجة من 0.01 لـ 9999.99';
    }
    final tags = _parseTags();
    if (tags == null) {
      _errors['tags'] = 'الوسوم: لحد 20 وسم، كل واحد لحد 40 حرف';
    }
    List<String>? options;
    List<String>? accepted;
    if (_type == 'mcq') {
      final typed = [for (final c in _options) c.text.trim()];
      if (typed.any((o) => o.length > 500)) {
        _errors['options'] = 'نص الاختيار طويل جدًا';
      } else if (!_inImage && typed.any((o) => o.isEmpty)) {
        _errors['options'] = 'اكتب اختيارين على الأقل، والصح واحد منهم';
      }
      options = typed.every((o) => o.isEmpty) ? null : typed;
      if (_correct.isEmpty) _errors['correct'] = 'اختار الإجابة الصح';
    } else if (_type == 'numeric') {
      final parsed = parseAcceptedAnswers(_accepted.text);
      if (parsed.answers.isEmpty) {
        _errors['accepted'] = 'اكتب الإجابة الصحيحة';
      } else if (parsed.invalid.isNotEmpty) {
        _errors['accepted'] = 'إجابات مش مظبوطة: ${parsed.invalid.join('، ')}';
      } else if (parsed.answers.length > 10 ||
          parsed.answers.any((a) => a.length > 40)) {
        _errors['accepted'] = 'لحد 10 إجابات، كل واحدة لحد 40 حرف';
      }
      accepted = parsed.answers;
    }
    if (_errors.isNotEmpty) {
      setState(() {
        _formError = null;
        _more =
            _more ||
            _errors.keys.any({'subject', 'explanation', 'tags'}.contains) ||
            (!_askStage && _errors.containsKey('stage'));
      });
      showFirstError(context);
      return;
    }
    final stage = _stage!;
    final grade = _grade != null && _grade!.endsWith('_$stage') ? _grade : null;
    setState(() {
      _saving = true;
      _formError = null;
    });
    try {
      final q = widget.question;
      if (q == null) {
        await widget.bank.createQuestion(
          QuestionDraft(
            subject: subject,
            stage: stage,
            type: _type,
            difficulty: _difficulty,
            gradeYear: grade,
            term: _term,
            lessonId: _lessonId,
            text: text.isEmpty ? null : text,
            imageId: _imageId,
            optionCount: _type == 'mcq' ? _options.length : null,
            options: options,
            optionsInImage: _type == 'mcq' && _inImage,
            correctOptions: _type == 'mcq' ? [..._correct] : null,
            acceptedAnswers: accepted,
            explanation: explanation.isEmpty ? null : explanation,
            explanationImageId: _explanationImageId,
            tags: tags,
            defaultMarks: marks,
          ),
        );
        if (!mounted) return;
        if (next) {
          savedFeedback(
            context,
            pop: false,
            message: 'اتحفظ. السؤال اللي بعده',
          );
          _startNext();
        } else {
          savedFeedback(context);
        }
      } else {
        final target = <String, dynamic>{
          'subject': subject,
          'stage': stage,
          'gradeYear': grade,
          'term': _term,
          'lessonId': _lessonId,
          'type': _type,
          'text': text.isEmpty ? null : text,
          'imageId': _imageId,
          'optionCount': _type == 'mcq' ? _options.length : null,
          'options': _type == 'mcq' ? options : null,
          'optionsAr': _type == 'mcq' ? q.optionsAr : null,
          'optionsInImage': _type == 'mcq' && _inImage,
          'correctOptions': _type == 'mcq' ? [..._correct] : null,
          'acceptedAnswers': accepted,
          'explanation': explanation.isEmpty ? null : explanation,
          'explanationImageId': _explanationImageId,
          'difficulty': _difficulty,
          'tags': tags,
          'defaultMarks': marks,
        };
        final fields = <String, dynamic>{
          for (final e in target.entries)
            if (!_same(e.key, e.value, q.raw[e.key])) e.key: e.value,
        };
        if (fields.isEmpty) {
          noChangesFeedback(context);
        } else {
          await widget.bank.patchQuestion(q.id, fields);
          if (mounted) savedFeedback(context);
        }
      }
    } on Object {
      if (mounted) {
        setState(() => _formError = 'متحفظش. راجع البيانات وجرّب تاني.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  static bool _same(String key, Object? mine, Object? stored) {
    if (key == 'defaultMarks') {
      return mine is Marks && stored is String && mine.toWire() == stored;
    }
    if (key == 'optionsInImage') return mine == (stored ?? false);
    return jsonEncode(mine) == jsonEncode(stored);
  }

  Future<void> _delete() async {
    final q = widget.question;
    if (q == null) return;
    final ok = await showDialog<bool>(
      context: context,
      barrierColor: MdColors.of(context).scrim,
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        child: MdDialog(
          title: 'حذف السؤال؟',
          body:
              'السؤال هيتحذف من البنك. الامتحانات اللي استخدمته بتفضل زي ما هي.',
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
    if (ok != true || !mounted) return;
    setState(() => _saving = true);
    try {
      await widget.bank.deleteQuestion(q.id);
      if (mounted) await Navigator.of(context).maybePop();
    } on Object {
      if (mounted) {
        setState(() {
          _saving = false;
          _formError = 'متحذفش. جرّب تاني.';
        });
      }
    }
  }

  Widget _chips<T>({
    required String title,
    required Map<T, String> items,
    required T? value,
    required void Function(T) onSelected,
    String? error,
    String keyPrefix = '',
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SectionTitle(title),
      const SizedBox(height: MdSpace.s2),
      Wrap(
        spacing: MdSpace.s2,
        runSpacing: MdSpace.s2,
        children: [
          for (final e in items.entries)
            ChoiceChip(
              key: keyPrefix.isEmpty ? null : Key('$keyPrefix${e.key}'),
              label: Text(e.value),
              selected: value == e.key,
              onSelected: (_) => onSelected(e.key),
            ),
        ],
      ),
      if (error != null) FieldError(error),
    ],
  );

  Widget _imageField(
    BuildContext context, {
    required String title,
    required String? imageId,
    required Uint8List? bytes,
    required bool explanation,
  }) {
    final c = MdColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (imageId != null)
          Padding(
            padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
            child: Row(
              children: [
                if (bytes != null)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(MdRadius.md),
                    child: Image.memory(
                      bytes,
                      height: 72,
                      width: 72,
                      fit: BoxFit.cover,
                      errorBuilder: (context, error, stack) =>
                          Icon(Icons.image_outlined, color: c.textMuted),
                    ),
                  )
                else
                  const MdPill(label: 'صورة مرفقة'),
                const SizedBox(width: MdSpace.s2),
                IconButton(
                  key: Key(
                    explanation ? 'removeExplanationImage' : 'removeImage',
                  ),
                  tooltip: 'إزالة الصورة',
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(() {
                    if (explanation) {
                      _explanationImageId = null;
                      _explanationImageBytes = null;
                    } else {
                      _imageId = null;
                      _imageBytes = null;
                    }
                  }),
                ),
              ],
            ),
          ),
        MdButton(
          key: Key(explanation ? 'pickExplanationImage' : 'pickImage'),
          label: imageId == null ? title : 'تغيير الصورة',
          icon: Icons.add_photo_alternate_outlined,
          kind: MdButtonKind.ghost,
          dense: true,
          loading: _uploading,
          onPressed: _uploading ? null : () => _pick(explanation: explanation),
        ),
        if (!explanation)
          if (_imageError case final e?) FieldError(e),
      ],
    );
  }

  Widget _optionRows(BuildContext context) {
    final c = MdColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('الاختيارات'),
        Text(
          'علّم على الصح.',
          style: MdType.bodyS.copyWith(color: c.textMuted),
        ),
        const SizedBox(height: MdSpace.s2),
        for (var i = 0; i < _options.length; i++)
          Padding(
            padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
            child: Row(
              children: [
                IconButton(
                  key: Key('correct$i'),
                  tooltip: 'إجابة صحيحة',
                  iconSize: 28,
                  icon: Icon(
                    _correct.contains(i)
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded,
                    color: _correct.contains(i) ? c.ok : c.textMuted,
                  ),
                  onPressed: () => _toggleCorrect(i),
                ),
                Expanded(
                  child: MdReadsAsTyped(
                    controller: _options[i],
                    builder: (context, direction) => TextField(
                      key: Key('option$i'),
                      controller: _options[i],
                      maxLength: 500,
                      textInputAction: TextInputAction.next,
                      textDirection: direction,
                      textAlign: alignOnPage(context, direction),
                      style: MdType.bodyL.copyWith(color: c.text),
                      decoration: InputDecoration(
                        isDense: true,
                        counterText: '',
                        hintText: _correct.length > 1 && _correct.first == i
                            ? 'اختيار ${i + 1} (الإجابة الأساسية)'
                            : 'اختيار ${i + 1}',
                        contentPadding: const EdgeInsetsDirectional.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                      ),
                    ),
                  ),
                ),
                if (_options.length > 2)
                  IconButton(
                    key: Key('removeOption$i'),
                    tooltip: 'حذف الاختيار',
                    icon: Icon(Icons.close_rounded, color: c.textMuted),
                    onPressed: () => _removeOption(i),
                  ),
              ],
            ),
          ),
        for (final k in const ['options', 'correct'])
          if (_errors[k] case final e?) FieldError(e),
        if (_options.length < 6)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: MdButton(
              key: const Key('addOption'),
              label: 'إضافة اختيار',
              kind: MdButtonKind.ghost,
              dense: true,
              onPressed: _addOption,
            ),
          ),
        if (_correct.length > 1)
          Padding(
            padding: const EdgeInsetsDirectional.only(top: MdSpace.s1),
            child: Text(
              'أول إجابة صح اخترتها هي الأساسية.',
              style: MdType.caption.copyWith(color: c.textMuted),
            ),
          ),
      ],
    );
  }

  /// Which stage and grade the question is for.
  Widget _stageAndGrade() {
    final stage = _stage;
    final grades = [
      for (final g in EgyptDefaults.grades.keys)
        if (EgyptDefaults.stageOf(g) == stage) g,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: MdSpace.s3,
      children: [
        _chips<String>(
          title: 'المرحلة',
          items: kStageLabels,
          value: stage,
          error: _errors['stage'],
          onSelected: (v) => setState(() {
            _stage = v;
            if (_grade != null && !_grade!.endsWith('_$v')) _grade = null;
          }),
        ),
        if (grades.isNotEmpty)
          Wrap(
            spacing: MdSpace.s2,
            runSpacing: MdSpace.s2,
            children: [
              for (final g in grades)
                ChoiceChip(
                  label: Text(EgyptDefaults.gradeSpoken(g)),
                  selected: _grade == g,
                  onSelected: (on) => setState(() => _grade = on ? g : null),
                ),
            ],
          ),
      ],
    );
  }

  List<Widget> _moreFields() => [
    MdTextField(
      key: const Key('subject'),
      label: 'المادة',
      controller: _subject,
      error: _errors['subject'],
      maxLength: 100,
    ),
    if (!_askStage) _stageAndGrade(),
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionTitle('الترم (اختياري)'),
        const SizedBox(height: MdSpace.s2),
        Wrap(
          spacing: MdSpace.s2,
          children: [
            for (final e in EgyptDefaults.terms.entries)
              ChoiceChip(
                label: Text(e.value),
                selected: _term == e.key,
                onSelected: (on) => setState(() => _term = on ? e.key : null),
              ),
          ],
        ),
      ],
    ),
    _chips<String>(
      title: 'مستوى الصعوبة',
      items: kDifficultyLabels,
      value: _difficulty,
      keyPrefix: 'difficulty:',
      onSelected: (v) => setState(() => _difficulty = v),
    ),
    MdReadsAsTyped(
      controller: _explanation,
      builder: (_, direction) => MdTextField(
        key: const Key('explanation'),
        label: 'شرح الإجابة (اختياري)',
        controller: _explanation,
        error: _errors['explanation'],
        maxLines: 3,
        maxLength: 5000,
        textDirection: direction,
      ),
    ),
    _imageField(
      context,
      title: 'صورة للشرح',
      imageId: _explanationImageId,
      bytes: _explanationImageBytes,
      explanation: true,
    ),
    MdTextField(
      key: const Key('tags'),
      label: 'وسوم (اختياري، تفصل بينها فاصلة)',
      controller: _tags,
      error: _errors['tags'],
    ),
  ];

  Widget _lessonField() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SectionTitle('الدرس (اختياري)'),
      const SizedBox(height: MdSpace.s2),
      InputDecorator(
        decoration: const InputDecoration(
          contentPadding: EdgeInsetsDirectional.symmetric(
            horizontal: 16,
            vertical: 4,
          ),
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String?>(
            key: const Key('lesson'),
            isExpanded: true,
            value: widget.lessons.any((l) => l.id == _lessonId)
                ? _lessonId
                : null,
            items: [
              const DropdownMenuItem<String?>(
                value: null,
                child: Text('من غير درس'),
              ),
              for (final l in widget.lessons)
                DropdownMenuItem<String?>(value: l.id, child: Text(l.name)),
            ],
            onChanged: (v) => setState(() => _lessonId = v),
          ),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final decimal = [
      FilteringTextInputFormatter.allow(RegExp(r'[0-9\u0660-\u0669.,\u066B]')),
    ];
    return FormList(
      controller: _scroll,
      children: [
        Row(
          spacing: MdSpace.s2,
          children: [
            for (final e in kQuestionTypeLabels.entries)
              Expanded(
                child: PickCell(
                  key: Key('type:${e.key}'),
                  label: e.value,
                  small: true,
                  section: MdSection.exam,
                  selected: _type == e.key,
                  onTap: () => setState(() => _type = e.key),
                ),
              ),
          ],
        ),
        MdReadsAsTyped(
          controller: _text,
          builder: (_, direction) => MdTextField(
            key: const Key('text'),
            label: 'السؤال',
            controller: _text,
            error: _errors['text'],
            maxLines: 4,
            maxLength: 5000,
            textDirection: direction,
          ),
        ),
        _imageField(
          context,
          title: 'صورة للسؤال',
          imageId: _imageId,
          bytes: _imageBytes,
          explanation: false,
        ),
        if (_type == 'mcq' && (_imageId != null || _inImage))
          SwitchListTile(
            key: const Key('optionsInImage'),
            contentPadding: EdgeInsets.zero,
            title: const Text('الاختيارات مكتوبة في الصورة'),
            value: _inImage,
            onChanged: (v) => setState(() => _inImage = v),
          ),
        if (_type == 'mcq') _optionRows(context),
        if (_type == 'numeric')
          MdTextField(
            key: const Key('accepted'),
            label: 'الإجابات المقبولة (واحدة في كل سطر)',
            hint: '3.5 أو 7/2',
            controller: _accepted,
            error: _errors['accepted'],
            maxLines: 3,
            textDirection: TextDirection.ltr,
          ),
        MdTextField(
          key: const Key('marks'),
          label: 'الدرجة',
          controller: _marks,
          error: _errors['marks'],
          keyboardType: TextInputType.number,
          inputFormatters: decimal,
          textDirection: TextDirection.ltr,
        ),
        if (_askStage) _stageAndGrade(),
        if (widget.lessons.isNotEmpty) _lessonField(),
        FormMore(
          open: _more,
          onToggle: () => setState(() => _more = !_more),
          note: 'المادة، الصعوبة، شرح الإجابة',
          children: _moreFields(),
        ),
        if (_formError != null)
          Text(
            _formError!,
            style: MdType.body.copyWith(color: MdColors.of(context).warn),
          ),
        SaveButton(onPressed: _saving ? null : _save, loading: _saving),
        if (widget.question == null)
          MdButton(
            key: const Key('saveAndNext'),
            label: 'حفظ وإضافة سؤال تاني',
            kind: MdButtonKind.ghost,
            expand: true,
            onPressed: _saving ? null : () => _save(next: true),
          ),
        if (widget.question != null)
          MdButton(
            key: const Key('deleteQuestion'),
            label: 'حذف السؤال',
            kind: MdButtonKind.danger,
            expand: true,
            onPressed: _saving ? null : _delete,
          ),
      ],
    );
  }
}
