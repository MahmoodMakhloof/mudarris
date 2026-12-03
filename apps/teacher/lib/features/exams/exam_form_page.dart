import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../core/egypt_defaults.dart';
import '../../data/repos/exams_repository.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/profile_repository.dart';
import '../../data/repos/staff_repository.dart';
import '../../data/repos/students_repository.dart';
import '../auth/auth_cubit.dart';
import 'exam_routes.dart';
import 'student_subset_dialog.dart';

final _isoDate = RegExp(r'^\d{4}-\d{2}-\d{2}$');
final _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

/// The exam form (create and edit): kind, group, title, subject, term, date,
/// duration and the settings of the contract table: shuffles, back button, the random
/// counts per student, and the participant, smart, bonus and show-wrong subsets and
/// the essay graders. Needs `create_exams` (fails closed: a user without it gets an
/// empty page and nothing is loaded).
///
/// Once the exam left draft/ready, the fields that decide which questions a student
/// gets are locked (as on the server).
class ExamFormPage extends StatelessWidget {
  const ExamFormPage({
    super.key,
    required this.exams,
    required this.groups,
    required this.students,
    this.staff,
    this.profile,
    this.examId,
  });

  final ExamsAccess exams;
  final GroupsAccess groups;
  final StudentsAccess students;

  /// Online only. Listing it needs `manage_employees`; without it the grader
  /// picker degrades to an "enter the staff id" field.
  final StaffAccess? staff;

  /// Supplies the default subject.
  final ProfileAccess? profile;

  /// The exam to edit; null creates one.
  final String? examId;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(examId == null ? 'امتحان جديد' : 'تعديل الامتحان'),
      ),
      body: PermissionGate(
        perm: kCreateExamsPerm,
        child: _ExamForm(
          exams: exams,
          groups: groups,
          students: students,
          staff: staff,
          profile: profile,
          examId: examId,
        ),
      ),
    );
  }
}

class _ExamForm extends StatefulWidget {
  const _ExamForm({
    required this.exams,
    required this.groups,
    required this.students,
    required this.staff,
    required this.profile,
    required this.examId,
  });

  final ExamsAccess exams;
  final GroupsAccess groups;
  final StudentsAccess students;
  final StaffAccess? staff;
  final ProfileAccess? profile;
  final String? examId;

  @override
  State<_ExamForm> createState() => _ExamFormState();
}

class _ExamFormState extends State<_ExamForm> {
  final _title = TextEditingController();
  final _subject = TextEditingController();
  final _date = TextEditingController();
  final _duration = TextEditingController(text: '45');
  final _qps = TextEditingController();
  final _essays = TextEditingController();
  final _graderId = TextEditingController();

  bool _loading = true;
  String? _loadError;
  ExamRow? _original;
  List<GroupEntry> _groups = const [];
  String _kind = 'online';
  String? _groupId;
  String? _term;
  bool _shuffleQuestions = false;
  bool _shuffleOptions = false;
  bool _allowBack = true;
  List<String> _participants = [];
  Map<String, int?> _smart = {};
  List<String> _bonus = [];
  List<String> _showWrong = [];
  Map<String, List<String>> _graders = {};
  List<StaffMember>? _candidates;
  final _errors = <String, String>{};
  String? _graderError;
  String? _saveError;
  bool _busy = false;
  bool _done = false;

  bool get _editing => widget.examId != null;
  bool get _locked =>
      _original != null && !examEditable(_original!.status.wire);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [
      _title,
      _subject,
      _date,
      _duration,
      _qps,
      _essays,
      _graderId,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      _groups = (await widget.groups.watchAll().first)
          .where((e) => e.group.status == GroupStatus.active)
          .toList();
      if (_editing) {
        final entry = await widget.exams.watchOne(widget.examId!).first;
        if (entry == null) {
          if (mounted) setState(() => _loadError = 'الامتحان غير موجود');
          return;
        }
        _fill(entry.exam);
      } else {
        final row = await widget.profile?.watch().first;
        final subjects = row?.subjects ?? const <String>[];
        if (subjects.isNotEmpty) _subject.text = subjects.first;
      }
      await _loadStaff();
    } on Object {
      if (mounted) setState(() => _loadError = 'تعذّر تحميل البيانات');
      return;
    }
    if (mounted) setState(() => _loading = false);
  }

  void _fill(ExamRow e) {
    _original = e;
    _kind = e.kind.wire;
    _groupId = e.groupId;
    _title.text = e.title;
    _subject.text = e.subject;
    _term = e.term?.wire;
    _date.text = e.examDate;
    _duration.text = '${e.durationMinutes}';
    _shuffleQuestions = e.shuffleQuestions;
    _shuffleOptions = e.shuffleOptions;
    _allowBack = e.allowBack;
    _qps.text = e.questionsPerStudent?.toString() ?? '';
    _essays.text = e.essaysPerStudent?.toString() ?? '';
    _participants = [...e.participantStudentIds];
    _smart = {for (final s in e.smartStudents) s.studentId: s.hardCount};
    _bonus = [...e.bonusStudentIds];
    _showWrong = [...e.showWrongAnswersStudentIds];
    _graders = {
      for (final g in e.essayGraders) g.staffId: [...g.questionIds],
    };
  }

  /// `GET /staff` needs `manage_employees`: without it (or when it fails) the
  /// picker falls back to the id field and nothing is fetched.
  Future<void> _loadStaff() async {
    final staff = widget.staff;
    final claims = claimsOf(context.read<AuthCubit>().state);
    final allowed =
        claims != null &&
        PermissionSet.fromClaims(claims).has('manage_employees');
    if (staff == null || !allowed) return;
    try {
      _candidates = essayGraderCandidates(await staff.list());
    } on Object {
      _candidates = null;
    }
  }

  // ---- reading the fields -------------------------------------------------

  int? _intField(TextEditingController c, int min, String key, String message) {
    final t = normalizeDigits(c.text.trim());
    if (t.isEmpty) return null;
    final v = int.tryParse(t);
    if (v == null || v < min || v > 300) {
      _errors[key] = message;
      return null;
    }
    return v;
  }

  bool _validDate(String t) {
    if (!_isoDate.hasMatch(t)) return false;
    final y = int.parse(t.substring(0, 4));
    final m = int.parse(t.substring(5, 7));
    final d = int.parse(t.substring(8, 10));
    final p = DateTime.utc(y, m, d);
    return p.year == y && p.month == m && p.day == d;
  }

  /// Every field as the contract names it, or null (with [_errors] filled) when
  /// something is invalid.
  Map<String, dynamic>? _read() {
    _errors.clear();
    final title = _title.text.trim();
    if (title.isEmpty) _errors['title'] = 'اكتب عنوان الامتحان';
    if (title.length > 200) _errors['title'] = 'العنوان أطول من 200 حرف';
    final subject = _subject.text.trim();
    if (subject.isEmpty) _errors['subject'] = 'اكتب المادة';
    if (subject.length > 100) _errors['subject'] = 'المادة أطول من 100 حرف';
    if (_groupId == null) _errors['group'] = 'اختر المجموعة';
    final date = normalizeDigits(_date.text.trim());
    if (!_validDate(date)) _errors['date'] = 'اكتب التاريخ بصيغة 2026-12-10';
    final dur = int.tryParse(normalizeDigits(_duration.text.trim()));
    if (dur == null || dur < 1 || dur > 600) {
      _errors['duration'] = 'المدة من 1 إلى 600 دقيقة';
    }
    final qps = _intField(_qps, 1, 'qps', 'العدد من 1 إلى 300');
    final essays = _intField(_essays, 0, 'essays', 'العدد من 0 إلى 300');
    if (_errors.isNotEmpty) return null;
    return {
      'kind': _kind,
      'groupId': _groupId,
      'title': title,
      'subject': subject,
      'term': _term,
      'examDate': date,
      'durationMinutes': dur,
      'shuffleQuestions': _shuffleQuestions,
      'shuffleOptions': _shuffleOptions,
      'allowBack': _allowBack,
      'questionsPerStudent': qps,
      'essaysPerStudent': essays,
      'participantStudentIds': [..._participants],
      'smartStudents': [
        for (final e in _smart.entries)
          {'studentId': e.key, if (e.value != null) 'hardCount': e.value},
      ],
      'bonusStudentIds': [..._bonus],
      'showWrongAnswersStudentIds': [..._showWrong],
      'essayGraders': [
        for (final e in _graders.entries)
          {'staffId': e.key, 'questionIds': e.value},
      ],
    };
  }

  /// What the stored exam holds for [key], in the same shape [_read] gives.
  Object? _storedValue(String key) {
    final e = _original!;
    return switch (key) {
      'kind' => e.kind.wire,
      'groupId' => e.groupId,
      'title' => e.title,
      'subject' => e.subject,
      'term' => e.term?.wire,
      'examDate' => e.examDate,
      'durationMinutes' => e.durationMinutes,
      'shuffleQuestions' => e.shuffleQuestions,
      'shuffleOptions' => e.shuffleOptions,
      'allowBack' => e.allowBack,
      'questionsPerStudent' => e.questionsPerStudent,
      'essaysPerStudent' => e.essaysPerStudent,
      'participantStudentIds' => e.participantStudentIds,
      'smartStudents' => [
        for (final s in e.smartStudents)
          {
            'studentId': s.studentId,
            if (s.hardCount != null) 'hardCount': s.hardCount,
          },
      ],
      'bonusStudentIds' => e.bonusStudentIds,
      'showWrongAnswersStudentIds' => e.showWrongAnswersStudentIds,
      'essayGraders' => [
        for (final g in e.essayGraders)
          {'staffId': g.staffId, 'questionIds': g.questionIds},
      ],
      _ => null,
    };
  }

  Future<void> _save() async {
    if (_busy || _done) return;
    final f = _read();
    if (f == null) {
      setState(() {});
      return;
    }
    setState(() {
      _busy = true;
      _saveError = null;
    });
    try {
      if (_editing) {
        final changed = <String, dynamic>{
          for (final e in f.entries)
            if (canonicalJson(e.value) != canonicalJson(_storedValue(e.key)))
              e.key: e.value,
        };
        if (changed.isNotEmpty) {
          await widget.exams.patch(widget.examId!, changed);
        }
      } else {
        await widget.exams.create(_draftOf(f));
      }
      _done = true;
      if (mounted && context.canPop()) context.pop();
    } on ExamLockedException {
      if (mounted) {
        setState(
          () => _saveError = 'لا يمكن تغيير هذه البيانات بعد بدء الامتحان.',
        );
      }
    } on Object {
      if (mounted) {
        setState(
          () => _saveError = 'تعذّر الحفظ. راجع البيانات وحاول مرة أخرى.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  ExamDraft _draftOf(Map<String, dynamic> f) => ExamDraft(
    kind: f['kind']! as String,
    groupId: f['groupId']! as String,
    title: f['title']! as String,
    subject: f['subject']! as String,
    term: f['term'] as String?,
    examDate: f['examDate']! as String,
    durationMinutes: f['durationMinutes']! as int,
    settings: ExamSettingsDraft(
      shuffleQuestions: f['shuffleQuestions']! as bool,
      shuffleOptions: f['shuffleOptions']! as bool,
      allowBack: f['allowBack']! as bool,
      questionsPerStudent: f['questionsPerStudent'] as int?,
      essaysPerStudent: f['essaysPerStudent'] as int?,
      participantStudentIds: _participants,
      smartStudents: [
        for (final e in _smart.entries)
          SmartStudent(studentId: e.key, hardCount: e.value),
      ],
      bonusStudentIds: _bonus,
      showWrongAnswersStudentIds: _showWrong,
      essayGraders: [
        for (final e in _graders.entries)
          EssayGrader(staffId: e.key, questionIds: e.value),
      ],
    ),
  );

  // ---- subsets ------------------------------------------------------------

  Future<void> _pickSubset({
    required String title,
    required Map<String, int?> initial,
    required void Function(Map<String, int?>) apply,
    bool withHardCount = false,
  }) async {
    final group = _groupId;
    if (group == null) {
      setState(() => _errors['group'] = 'اختر المجموعة');
      return;
    }
    final list = (await widget.students.watch(groupId: group).first)
        .map((e) => e.student)
        .toList();
    if (!mounted) return;
    final result = await showStudentSubsetDialog(
      context,
      title: title,
      students: list,
      initial: initial,
      withHardCount: withHardCount,
    );
    if (result != null) setState(() => apply(result));
  }

  void _addGraderId() {
    final id = _graderId.text.trim().toLowerCase();
    if (!_uuid.hasMatch(id)) {
      setState(() => _graderError = 'معرّف المساعد غير صحيح');
      return;
    }
    if (_graders.length >= 20 && !_graders.containsKey(id)) {
      setState(() => _graderError = 'الحد الأقصى 20 مصححًا');
      return;
    }
    setState(() {
      _graders.putIfAbsent(id, () => []);
      _graderError = null;
      _graderId.clear();
    });
  }

  // ---- build --------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    if (_loading && _loadError == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_loadError != null) {
      return Center(child: MdEmptyState(title: _loadError!));
    }
    final c = MdColors.of(context);
    final locked = _locked;
    return SingleChildScrollView(
      padding: const EdgeInsetsDirectional.all(MdSpace.s4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (locked)
            Padding(
              padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s3),
              child: Text(
                'بدأ الامتحان: لا يمكن تغيير نوعه ولا عدد الأسئلة ولا خلطها ولا قوائم الطلاب الخاصة.',
                key: const Key('lockedNote'),
                style: MdType.bodyS.copyWith(color: c.warn),
              ),
            ),
          if (!locked) ...[
            _label('نوع الامتحان'),
            Wrap(
              spacing: MdSpace.s2,
              children: [
                ChoiceChip(
                  key: const Key('kind:online'),
                  label: const Text('أونلاين'),
                  selected: _kind == 'online',
                  onSelected: (_) => setState(() => _kind = 'online'),
                ),
                ChoiceChip(
                  key: const Key('kind:paper'),
                  label: const Text('ورقي'),
                  selected: _kind == 'paper',
                  onSelected: (_) => setState(() => _kind = 'paper'),
                ),
              ],
            ),
            const SizedBox(height: MdSpace.s3),
          ],
          MdTextField(
            key: const Key('title'),
            label: 'عنوان الامتحان',
            controller: _title,
            error: _errors['title'],
            maxLength: 200,
          ),
          _label('المجموعة'),
          Wrap(
            spacing: MdSpace.s2,
            runSpacing: MdSpace.s1,
            children: [
              for (final g in _groups)
                ChoiceChip(
                  key: Key('group:${g.group.id}'),
                  label: Text(g.group.name),
                  selected: _groupId == g.group.id,
                  onSelected: (_) => setState(() {
                    if (_groupId != g.group.id) {
                      // Subsets name students of the group: a new group clears them.
                      _participants = [];
                      _smart = {};
                      _bonus = [];
                      _showWrong = [];
                    }
                    _groupId = g.group.id;
                  }),
                ),
            ],
          ),
          if (_errors['group'] != null) _error(_errors['group']!),
          const SizedBox(height: MdSpace.s3),
          MdTextField(
            key: const Key('subject'),
            label: 'المادة',
            controller: _subject,
            error: _errors['subject'],
            maxLength: 100,
          ),
          _label('الترم (اختياري)'),
          Wrap(
            spacing: MdSpace.s2,
            children: [
              for (final t in EgyptDefaults.terms.entries)
                ChoiceChip(
                  key: Key('term:${t.key}'),
                  label: Text(t.value),
                  selected: _term == t.key,
                  onSelected: (sel) =>
                      setState(() => _term = sel ? t.key : null),
                ),
            ],
          ),
          const SizedBox(height: MdSpace.s3),
          MdTextField(
            key: const Key('examDate'),
            label: 'تاريخ الامتحان (2026-12-10)',
            controller: _date,
            error: _errors['date'],
            keyboardType: TextInputType.datetime,
            textDirection: TextDirection.ltr,
          ),
          MdTextField(
            key: const Key('duration'),
            label: 'المدة بالدقائق',
            controller: _duration,
            error: _errors['duration'],
            keyboardType: TextInputType.number,
          ),
          const SizedBox(height: MdSpace.s2),
          _switch(
            'shuffleQuestions',
            'خلط ترتيب الأسئلة',
            _shuffleQuestions,
            locked ? null : (v) => setState(() => _shuffleQuestions = v),
          ),
          _switch(
            'shuffleOptions',
            'خلط ترتيب الاختيارات',
            _shuffleOptions,
            locked ? null : (v) => setState(() => _shuffleOptions = v),
          ),
          _switch(
            'allowBack',
            'السماح بالرجوع للسؤال السابق',
            _allowBack,
            (v) => setState(() => _allowBack = v),
          ),
          const SizedBox(height: MdSpace.s2),
          MdTextField(
            key: const Key('questionsPerStudent'),
            label: 'عدد الأسئلة لكل طالب (فارغ = الكل)',
            controller: _qps,
            error: _errors['qps'],
            keyboardType: TextInputType.number,
            enabled: !locked,
          ),
          MdTextField(
            key: const Key('essaysPerStudent'),
            label: 'عدد الأسئلة المقالية لكل طالب (فارغ = الكل)',
            controller: _essays,
            error: _errors['essays'],
            keyboardType: TextInputType.number,
            enabled: !locked,
          ),
          const SizedBox(height: MdSpace.s2),
          _subsetButton(
            'participants',
            'الطلاب المشاركون (فارغ = كل المجموعة)',
            _participants.length,
            () => _pickSubset(
              title: 'الطلاب المشاركون',
              initial: {for (final id in _participants) id: null},
              apply: (r) => _participants = r.keys.toList(),
            ),
          ),
          _subsetButton(
            'smartStudents',
            'طلاب بأسئلة صعبة إضافية (ذكي)',
            _smart.length,
            locked
                ? null
                : () => _pickSubset(
                    title: 'الطلاب الأذكياء',
                    initial: _smart,
                    withHardCount: true,
                    apply: (r) => _smart = r,
                  ),
          ),
          _subsetButton(
            'bonusStudents',
            'طلاب بأسئلة إضافية (بونص)',
            _bonus.length,
            locked
                ? null
                : () => _pickSubset(
                    title: 'طلاب البونص',
                    initial: {for (final id in _bonus) id: null},
                    apply: (r) => _bonus = r.keys.toList(),
                  ),
          ),
          _subsetButton(
            'showWrong',
            'طلاب يرون إجاباتهم الخاطئة',
            _showWrong.length,
            () => _pickSubset(
              title: 'طلاب يرون الإجابات الخاطئة',
              initial: {for (final id in _showWrong) id: null},
              apply: (r) => _showWrong = r.keys.toList(),
            ),
          ),
          const SizedBox(height: MdSpace.s4),
          _label('مصححو الأسئلة المقالية'),
          _graderSection(c),
          if (_saveError != null) ...[
            const SizedBox(height: MdSpace.s3),
            _error(_saveError!),
          ],
          const SizedBox(height: MdSpace.s4),
          MdButton(
            key: const Key('save'),
            label: _editing ? 'حفظ التعديلات' : 'إنشاء الامتحان',
            expand: true,
            onPressed: _busy ? null : _save,
          ),
        ],
      ),
    );
  }

  Widget _graderSection(MdColors c) {
    final candidates = _candidates;
    final known = {for (final m in candidates ?? const <StaffMember>[]) m.id};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (candidates != null)
          for (final m in candidates)
            CheckboxListTile(
              key: Key('grader:${m.id}'),
              contentPadding: EdgeInsets.zero,
              title: Text(m.displayName),
              value: _graders.containsKey(m.id),
              onChanged: (v) => setState(() {
                if (v ?? false) {
                  _graders.putIfAbsent(m.id, () => []);
                } else {
                  _graders.remove(m.id);
                }
              }),
            )
        else ...[
          Text(
            'اكتب معرّف المساعد لإضافته مصححًا.',
            style: MdType.bodyS.copyWith(color: c.textMuted),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: MdTextField(
                  key: const Key('graderId'),
                  label: 'معرّف المساعد',
                  controller: _graderId,
                  error: _graderError,
                  textDirection: TextDirection.ltr,
                ),
              ),
              const SizedBox(width: MdSpace.s2),
              MdButton(
                key: const Key('addGrader'),
                label: 'إضافة',
                kind: MdButtonKind.secondary,
                onPressed: _addGraderId,
              ),
            ],
          ),
        ],
        // Graders the picker does not list (typed ids, or no longer active) stay
        // visible and removable.
        Wrap(
          spacing: MdSpace.s2,
          children: [
            for (final id in _graders.keys)
              if (!known.contains(id))
                InputChip(
                  key: Key('removeGrader:$id'),
                  label: Text(id.substring(0, 8)),
                  onDeleted: () => setState(() => _graders.remove(id)),
                ),
          ],
        ),
      ],
    );
  }

  Widget _label(String text) => Padding(
    padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s1),
    child: Text(
      text,
      style: MdType.bodyS.copyWith(
        color: MdColors.of(context).text,
        fontWeight: FontWeight.w500,
      ),
    ),
  );

  Widget _error(String text) => Padding(
    padding: const EdgeInsetsDirectional.only(top: MdSpace.s1),
    child: Text(
      text,
      style: MdType.bodyS.copyWith(color: MdColors.of(context).warn),
    ),
  );

  Widget _switch(
    String key,
    String label,
    bool value,
    ValueChanged<bool>? onChanged,
  ) => SwitchListTile(
    key: Key(key),
    contentPadding: EdgeInsets.zero,
    title: Text(label),
    value: value,
    onChanged: onChanged,
  );

  Widget _subsetButton(
    String key,
    String label,
    int count,
    VoidCallback? onPressed,
  ) => Padding(
    padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
    child: MdButton(
      key: Key(key),
      label: count == 0 ? label : '$label ($count)',
      kind: MdButtonKind.secondary,
      expand: true,
      onPressed: onPressed,
    ),
  );
}
