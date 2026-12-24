import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/permission_gate.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/money_repository.dart'
    show CollectInputError, parseFeeInput;
import '../../data/repos/profile_repository.dart';
import '../../data/repos/students_repository.dart';
import '../groups/week_slots.dart';
import '../settings/exemption_reasons_page.dart' show askNewReason;
import '../settings/settings_widgets.dart';
import '../subscription/upgrade_sheet.dart';
import 'start_month.dart';
import 'tabs/profile_tab.dart' show statusLabel;

/// Creates a student, or edits [studentId] (read from the local table). Needs
/// `edit_students`; fails closed.
class StudentFormPage extends StatefulWidget {
  const StudentFormPage({
    super.key,
    required this.students,
    this.groups,
    this.profile,
    this.studentId,
    this.prefill,
    this.onCreate,
    this.title,
    this.planPreflight,
    this.groupId,
    this.gradeYear,
    this.onImport,
  });

  final StudentsAccess students;
  final GroupsAccess? groups;

  /// Opens the page that adds many at once (null: not offered).
  final VoidCallback? onImport;

  /// The group a new student starts in.
  final String? groupId;

  /// His grade, when it is known before he has a group: its groups are offered first.
  final String? gradeYear;

  /// Where the exemption reasons (for a free student) come from.
  final ProfileAccess? profile;
  final String? studentId;

  /// A new student starts from these values (a registration being converted).
  final StudentDraft? prefill;

  /// Replaces `students.create` for a new student (the registration convert
  /// queues its own command); the form is otherwise the same.
  final Future<void> Function(StudentDraft draft)? onCreate;
  final String? title;

  /// Online check of the plan before a create is queued; non-null = refused (shows the upgrade sheet).
  final Future<PlanLimitInfo?> Function()? planPreflight;

  @override
  State<StudentFormPage> createState() => _StudentFormPageState();
}

class _StudentFormPageState extends State<StudentFormPage> {
  StudentRow? _student;
  List<GroupEntry> _groups = const [];
  List<ExemptionReason> _reasons = const [];
  StartMonths? _months;
  bool _ready = false;
  bool _missing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final id = widget.studentId;
    if (id != null) {
      try {
        final e = await widget.students.watchOne(id).first;
        if (e == null) {
          if (mounted) setState(() => _missing = true);
          return;
        }
        _student = e.student;
      } on Object {
        if (mounted) setState(() => _missing = true);
        return;
      }
    }
    try {
      final all = await widget.groups?.watchAll().first ?? const [];
      final grade = widget.gradeYear;
      _groups = [
        for (final g in all)
          if (grade != null && g.group.gradeYear == grade) g,
        for (final g in all)
          if (grade == null || g.group.gradeYear != grade) g,
      ];
    } on Object {
      // No group choice: the student stays without a group.
    }
    try {
      final row = await widget.profile?.watch().firstWhere((r) => r != null);
      _reasons = row?.billing.exemptionReasons ?? const [];
    } on Object {
      // No reasons: a free discount cannot be chosen until the profile loads.
    }
    if (id == null) _months = await StartMonths.load(widget.profile);
    if (mounted) setState(() => _ready = true);
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.studentId != null;
    return Scaffold(
      appBar: MdAppBar(
        title: widget.title ?? (editing ? 'تعديل طالب' : 'طالب جديد'),
        section: MdSection.people,
      ),
      body: PermissionGate(
        perm: kEditStudents,
        child: _missing
            ? const Center(child: MdEmptyState(title: 'الطالب مش موجود'))
            : !_ready
            ? const Center(child: CircularProgressIndicator())
            : _StudentForm(
                students: widget.students,
                student: _student,
                groups: _groups,
                reasons: _reasons,
                months: _months,
                profile: widget.profile,
                prefill: widget.prefill,
                onCreate: widget.onCreate,
                planPreflight: widget.planPreflight,
                groupId: widget.groupId,
                onImport: editing ? null : widget.onImport,
              ),
      ),
    );
  }
}

class _StudentForm extends StatefulWidget {
  const _StudentForm({
    required this.students,
    required this.student,
    required this.groups,
    required this.reasons,
    this.months,
    this.profile,
    this.prefill,
    this.onCreate,
    this.planPreflight,
    this.groupId,
    this.onImport,
  });

  final StudentsAccess students;
  final VoidCallback? onImport;
  final String? groupId;
  final StudentRow? student;
  final List<GroupEntry> groups;
  final List<ExemptionReason> reasons;

  /// For a new student: the months his fees can begin with.
  final StartMonths? months;

  /// Where a new exemption reason is saved.
  final ProfileAccess? profile;
  final StudentDraft? prefill;
  final Future<void> Function(StudentDraft draft)? onCreate;
  final Future<PlanLimitInfo?> Function()? planPreflight;

  @override
  State<_StudentForm> createState() => _StudentFormState();
}

class _StudentFormState extends State<_StudentForm> {
  late List<ExemptionReason> _reasons = widget.reasons;
  late final _name = TextEditingController(
    text: widget.student?.name ?? widget.prefill?.name,
  );
  late final _phone = TextEditingController(
    text: widget.student?.phone ?? widget.prefill?.phone,
  );
  late final _parentName = TextEditingController(
    text: widget.student?.parentName,
  );
  late final _parentPhone = TextEditingController(
    text: widget.student?.parentPhone ?? widget.prefill?.parentPhone,
  );
  late final _notes = TextEditingController(text: widget.student?.notes);
  late String? _groupId =
      widget.student?.groupId ??
      (widget.student != null
          ? null
          : widget.groups.any((g) => g.group.id == widget.groupId)
          ? widget.groupId
          : widget.groups.length == 1
          ? widget.groups.single.group.id
          : null);
  final _nameFocus = FocusNode();
  late StartMonth? _start = widget.months?.forNew;

  /// The group he pays by the month in, while he is new; null when there is nothing to choose.
  GroupRow? get _startGroup {
    if (widget.student != null || widget.months == null) return null;
    if (_discount == DiscountType.free) return null;
    final g = groupOf(widget.groups, _groupId);
    return StartMonthField.asksFor(g) ? g : null;
  }

  /// The rarely needed fields are open: always for a student being changed, or when the form starts with one of them.
  late bool _more =
      widget.student != null ||
      _discount != DiscountType.none ||
      (widget.prefill?.phone ?? '').isNotEmpty;
  static const _inMore = {
    'phone',
    'parentName',
    'notes',
    'discountValue',
    'exemptionReason',
    'customMonthlyFee',
  };
  late StudentStatus _status = widget.student?.status ?? StudentStatus.active;
  // A registration that asked for an exemption starts as a free student with
  // that reason (when the profile knows it); the teacher can change it.
  late final String? _prefillReason =
      _reasons.any((r) => r.key == widget.prefill?.exemptionReason)
      ? widget.prefill?.exemptionReason
      : null;
  late DiscountType _discount =
      widget.student?.discountType == null ||
          widget.student!.discountType == DiscountType.unknown
      ? (_prefillReason != null ? DiscountType.free : DiscountType.none)
      : widget.student!.discountType;
  late String? _reason = widget.student?.exemptionReason ?? _prefillReason;
  late bool _isPercent = widget.student?.discountIsPercent ?? true;
  late final _discountValue = TextEditingController(
    text: _feeText(widget.student?.discountValue),
  );
  late bool _isPrivate = widget.student?.isPrivate ?? false;
  late final _customFee = TextEditingController(
    text: _feeText(widget.student?.customMonthlyFee),
  );
  late List<ScheduleItem> _privateSchedule = List.of(
    widget.student?.privateSchedule ?? const [],
  );

  static String _feeText(Money? m) => m == null || m.piastres == 0
      ? ''
      : m.toWire().replaceAll(RegExp(r'\.00$'), '');
  final _errors = <String, String>{};
  String? _formError;
  bool _saving = false;

  @override
  void dispose() {
    for (final c in [
      _name,
      _phone,
      _parentName,
      _parentPhone,
      _notes,
      _discountValue,
      _customFee,
    ]) {
      c.dispose();
    }
    _nameFocus.dispose();
    super.dispose();
  }

  /// Canonical phone, or null for blank; sets [key]'s error when invalid.
  String? _phoneOf(TextEditingController c, String key) {
    final t = c.text.trim();
    if (t.isEmpty) return null;
    final p = canonicalPhone(t);
    if (p == null) _errors[key] = 'اكتب رقم موبايل مصري صحيح';
    return p;
  }

  String? _blankToNull(TextEditingController c) {
    final t = c.text.trim();
    return t.isEmpty ? null : t;
  }

  Money? _discountAmount;
  Money? _feeAmount;

  /// The discount and fee rules, with their Arabic messages (the repository
  /// checks the same rules again before anything is queued).
  bool _validateMoney() {
    _discountAmount = null;
    _feeAmount = null;
    if (_discount == DiscountType.custom) {
      try {
        final v = parseFeeInput(_discountValue.text, field: 'discountValue');
        if (_isPercent && v.piastres > 10000) {
          _errors['discountValue'] = 'النسبة مبتزيدش عن 100';
        } else {
          _discountAmount = v;
        }
      } on CollectInputError catch (e) {
        _errors['discountValue'] = e.message;
      }
    }
    if (_discount == DiscountType.free) {
      final known = _reasons.any((r) => r.key == _reason);
      if (!known) _errors['exemptionReason'] = 'اختار سبب الإعفاء';
    }
    if (_isPrivate && _customFee.text.trim().isNotEmpty) {
      try {
        _feeAmount = parseFeeInput(_customFee.text, field: 'customMonthlyFee');
      } on CollectInputError catch (e) {
        _errors['customMonthlyFee'] = e.message;
      }
    }
    return !_errors.containsKey('discountValue') &&
        !_errors.containsKey('exemptionReason') &&
        !_errors.containsKey('customMonthlyFee');
  }

  bool get _mayAddReason =>
      widget.profile != null && context.can(kManageSettings);

  /// Adds a reason from here: the teacher need not leave a half-filled form for the settings.
  Future<void> _newReason() async {
    final next = await askNewReason(
      context,
      profile: widget.profile!,
      reasons: _reasons,
    );
    if (next == null || !mounted) return;
    setState(() {
      _reasons = next;
      _reason = next.last.key;
      _errors.remove('exemptionReason');
    });
  }

  /// Empties the form for the next student and keeps the group.
  void _startNext(String saved) {
    for (final c in [
      _name,
      _phone,
      _parentName,
      _parentPhone,
      _notes,
      _discountValue,
      _customFee,
    ]) {
      c.clear();
    }
    setState(() {
      _discount = DiscountType.none;
      _reason = null;
      _isPrivate = false;
      _privateSchedule = [];
      _more = false;
    });
    _nameFocus.requestFocus();
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('اتضاف $saved')));
  }

  Future<void> _save({bool another = false}) async {
    _errors.clear();
    final name = _name.text.trim();
    if (name.isEmpty) _errors['name'] = 'اكتب اسم الطالب';
    if (name.length > 200) _errors['name'] = 'الاسم طويل جدًا';
    final phone = _phoneOf(_phone, 'phone');
    final parentPhone = _phoneOf(_parentPhone, 'parentPhone');
    final parentName = _blankToNull(_parentName);
    if ((parentName ?? '').length > 200) {
      _errors['parentName'] = 'الاسم طويل جدًا';
    }
    final notes = _blankToNull(_notes);
    if ((notes ?? '').length > 2000) _errors['notes'] = 'الملاحظات طويلة جدًا';
    final moneyOk = _validateMoney();
    if (_errors.isNotEmpty || !moneyOk) {
      setState(() {
        _formError = null;
        _more = _more || _errors.keys.any(_inMore.contains);
      });
      showFirstError(context);
      return;
    }
    setState(() {
      _saving = true;
      _formError = null;
    });
    try {
      final s = widget.student;
      if (s == null) {
        // Online and the plan refuses: explain instead of queueing a create the server will remove.
        final refused = await widget.planPreflight?.call();
        if (refused != null) {
          if (mounted) await UpgradeSheet.show(context, refused);
          return;
        }
        final draft = StudentDraft(
          name: name,
          phone: phone,
          parentName: parentName,
          parentPhone: parentPhone,
          groupId: _groupId,
          notes: notes,
          discountType: _discount == DiscountType.none ? null : _discount.wire,
          discountValue: _discountAmount,
          discountIsPercent: _discount == DiscountType.custom
              ? _isPercent
              : null,
          exemptionReason: _discount == DiscountType.free ? _reason : null,
          isPrivate: _isPrivate ? true : null,
          customMonthlyFee: _isPrivate ? _feeAmount : null,
          privateSchedule: _isPrivate && _privateSchedule.isNotEmpty
              ? _privateSchedule
              : null,
          joinDate: _startGroup == null
              ? null
              : widget.months!.joinDate(_start!),
        );
        final onCreate = widget.onCreate;
        if (onCreate != null) {
          await onCreate(draft);
        } else {
          await widget.students.create(draft);
        }
        if (!mounted) return;
        if (another) {
          _startNext(name);
        } else {
          savedFeedback(context);
        }
      } else {
        final fields = <String, dynamic>{
          if (name != s.name) 'name': name,
          if (phone != s.phone) 'phone': phone,
          if (parentName != s.parentName) 'parentName': parentName,
          if (parentPhone != s.parentPhone) 'parentPhone': parentPhone,
          if (_groupId != s.groupId) 'groupId': _groupId,
          if (notes != s.notes) 'notes': notes,
          if (_status != s.status) 'status': _status.wire,
          ..._moneyFields(s),
        };
        if (fields.isEmpty) {
          noChangesFeedback(context);
        } else {
          await widget.students.patch(
            s.id,
            fields,
            exemptionKeys: {for (final r in _reasons) r.key},
          );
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

  /// What changed in the money fields of [s].
  Map<String, dynamic> _moneyFields(StudentRow s) {
    bool same(List<ScheduleItem> a, List<ScheduleItem> b) =>
        a.length == b.length &&
        [for (var i = 0; i < a.length; i++) a[i].toJson()].toString() ==
            [for (var i = 0; i < b.length; i++) b[i].toJson()].toString();
    final free = _discount == DiscountType.free;
    final custom = _discount == DiscountType.custom;
    final newReason = free ? _reason : null;
    return {
      if (_discount != s.discountType) 'discountType': _discount.wire,
      if (newReason != s.exemptionReason) 'exemptionReason': newReason,
      if (custom && _discountAmount != s.discountValue)
        'discountValue': _discountAmount,
      if (custom && _isPercent != s.discountIsPercent)
        'discountIsPercent': _isPercent,
      if (_isPrivate != s.isPrivate) 'isPrivate': _isPrivate,
      if (_isPrivate && _feeAmount != s.customMonthlyFee)
        'customMonthlyFee': _feeAmount,
      if (_isPrivate && !same(_privateSchedule, s.privateSchedule ?? const []))
        'privateSchedule': _privateSchedule.isEmpty ? null : _privateSchedule,
    };
  }

  static String _discountLabel(DiscountType d) => switch (d) {
    DiscountType.none => 'من غير خصم',
    DiscountType.sibling => 'خصم إخوة',
    DiscountType.free => 'مجاني (إعفاء)',
    DiscountType.custom => 'خصم مخصص',
    DiscountType.unknown => '',
  };

  Widget _moneySection(BuildContext context) {
    final c = MdColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('الخصم والمصاريف'),
        const SizedBox(height: MdSpace.s2),
        Wrap(
          spacing: MdSpace.s2,
          runSpacing: MdSpace.s2,
          children: [
            for (final d in const [
              DiscountType.none,
              DiscountType.sibling,
              DiscountType.free,
              DiscountType.custom,
            ])
              ChoiceChip(
                key: Key('discount:${d.wire}'),
                label: Text(_discountLabel(d)),
                selected: _discount == d,
                onSelected: (_) => setState(() {
                  _discount = d;
                  _errors.remove('discountValue');
                  _errors.remove('exemptionReason');
                }),
              ),
          ],
        ),
        if (_discount == DiscountType.sibling)
          Padding(
            padding: const EdgeInsetsDirectional.only(top: MdSpace.s2),
            child: Text(
              'نسبة خصم الإخوة من إعدادات الحساب، وتتطبق على الأخ الأصغر.',
              style: MdType.caption.copyWith(color: c.textMuted),
            ),
          ),
        if (_discount == DiscountType.free) ...[
          const SizedBox(height: MdSpace.s3),
          if (_reasons.isEmpty && !_mayAddReason)
            Text(
              'مفيش أسباب إعفاء متسجلة. اللي معاه صلاحية الإعدادات يضيفها.',
              key: const Key('noReasons'),
              style: MdType.caption.copyWith(color: c.warn),
            )
          else
            Wrap(
              spacing: MdSpace.s2,
              runSpacing: MdSpace.s2,
              children: [
                for (final r in _reasons)
                  ChoiceChip(
                    key: Key('reason:${r.key}'),
                    label: Text(r.label),
                    selected: _reason == r.key,
                    onSelected: (_) => setState(() {
                      _reason = r.key;
                      _errors.remove('exemptionReason');
                    }),
                  ),
                if (_mayAddReason)
                  ActionChip(
                    key: const Key('newReason'),
                    avatar: Icon(Icons.add, size: 18, color: c.primaryText),
                    label: Text(_reasons.isEmpty ? 'اكتب السبب' : 'سبب تاني'),
                    onPressed: _newReason,
                  ),
              ],
            ),
          if (_errors['exemptionReason'] case final e?)
            FieldError(e, key: const Key('exemptionError')),
        ],
        if (_discount == DiscountType.custom) ...[
          const SizedBox(height: MdSpace.s3),
          Wrap(
            spacing: MdSpace.s2,
            children: [
              ChoiceChip(
                key: const Key('isPercent:true'),
                label: const Text('نسبة %'),
                selected: _isPercent,
                onSelected: (_) => setState(() => _isPercent = true),
              ),
              ChoiceChip(
                key: const Key('isPercent:false'),
                label: const Text('مبلغ ثابت'),
                selected: !_isPercent,
                onSelected: (_) => setState(() => _isPercent = false),
              ),
            ],
          ),
          const SizedBox(height: MdSpace.s2),
          MdTextField(
            key: const Key('discountValue'),
            label: _isPercent ? 'نسبة الخصم (0 - 100)' : 'مبلغ الخصم (جنيه)',
            controller: _discountValue,
            error: _errors['discountValue'],
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            textDirection: TextDirection.ltr,
          ),
        ],
        const SizedBox(height: MdSpace.s3),
        SwitchListTile(
          key: const Key('isPrivate'),
          contentPadding: EdgeInsets.zero,
          title: const Text('طالب خصوصي'),
          value: _isPrivate,
          onChanged: (v) => setState(() => _isPrivate = v),
        ),
        if (_isPrivate) ...[
          MdTextField(
            key: const Key('customMonthlyFee'),
            label: 'المصروف الشهري الخاص (اختياري)',
            controller: _customFee,
            error: _errors['customMonthlyFee'],
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            textDirection: TextDirection.ltr,
          ),
          const SizedBox(height: MdSpace.s3),
          const SectionTitle('مواعيد الدروس الخصوصية'),
          const SizedBox(height: MdSpace.s2),
          WeekSlots(
            key: const Key('privateSchedule'),
            initial: _privateSchedule,
            withPlace: false,
            section: MdSection.people,
            onChanged: (items) => _privateSchedule = items,
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final isNew = widget.student == null;
    return FormList(
      children: [
        if (widget.onImport != null)
          MdListRow(
            key: const Key('toImport'),
            title: 'عندك أسماء كتير؟',
            subtitle: 'مرة واحدة من Excel أو واتساب',
            leading: const MdIconTile(
              Icons.playlist_add_rounded,
              section: MdSection.people,
            ),
            trailing: const Icon(Icons.chevron_right_rounded, size: 22),
            onTap: widget.onImport,
          ),
        MdTextField(
          key: const Key('name'),
          label: 'اسم الطالب',
          controller: _name,
          focusNode: _nameFocus,
          error: _errors['name'],
          textInputAction: TextInputAction.next,
        ),
        MdTextField(
          key: const Key('parentPhone'),
          label: 'موبايل ولي الأمر',
          hint: '01012345678',
          controller: _parentPhone,
          error: _errors['parentPhone'],
          keyboardType: TextInputType.phone,
          textDirection: TextDirection.ltr,
        ),
        if (widget.groups.isNotEmpty)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionTitle('المجموعة'),
              const SizedBox(height: MdSpace.s2),
              Wrap(
                spacing: MdSpace.s2,
                runSpacing: MdSpace.s2,
                children: [
                  for (final g in widget.groups)
                    MdChip(
                      key: Key('group:${g.group.id}'),
                      label: g.group.name,
                      color: groupAccent(g.group.color, g.group.id).color,
                      selected: _groupId == g.group.id,
                      onTap: () => setState(() => _groupId = g.group.id),
                    ),
                  MdChip(
                    key: const Key('group:none'),
                    label: 'من غير مجموعة',
                    selected: _groupId == null,
                    onTap: () => setState(() => _groupId = null),
                  ),
                ],
              ),
            ],
          ),
        if (_startGroup case final g?)
          StartMonthField(
            months: widget.months!,
            value: _start!,
            // A discount or a fee of his own makes it another sum.
            price: _discount == DiscountType.none && !_isPrivate
                ? g.pricePerMonth
                : null,
            onChanged: (s) => setState(() => _start = s),
          ),
        if (widget.student != null)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionTitle('الحالة'),
              const SizedBox(height: MdSpace.s2),
              Wrap(
                spacing: MdSpace.s2,
                children: [
                  for (final s in const [
                    StudentStatus.active,
                    StudentStatus.inactive,
                    StudentStatus.suspended,
                  ])
                    ChoiceChip(
                      key: Key('status:${s.wire}'),
                      label: Text(statusLabel(s)),
                      selected: _status == s,
                      onSelected: (_) => setState(() => _status = s),
                    ),
                ],
              ),
            ],
          ),
        FormMore(
          open: _more,
          onToggle: () => setState(() => _more = !_more),
          note: 'موبايل الطالب، الخصم، خصوصي، ملاحظات',
          children: [
            MdTextField(
              key: const Key('phone'),
              label: 'موبايل الطالب (اختياري)',
              controller: _phone,
              error: _errors['phone'],
              keyboardType: TextInputType.phone,
              textDirection: TextDirection.ltr,
            ),
            MdTextField(
              key: const Key('parentName'),
              label: 'اسم ولي الأمر (اختياري)',
              controller: _parentName,
              error: _errors['parentName'],
            ),
            _moneySection(context),
            MdTextField(
              key: const Key('notes'),
              label: 'ملاحظات (اختياري)',
              controller: _notes,
              error: _errors['notes'],
              maxLines: 3,
            ),
          ],
        ),
        if (_formError != null)
          Text(_formError!, style: MdType.bodyS.copyWith(color: c.warn)),
        SaveButton(onPressed: _saving ? null : _save, loading: _saving),
        if (isNew && widget.onCreate == null)
          MdButton(
            key: const Key('saveAndNext'),
            label: 'حفظ وإضافة طالب تاني',
            kind: MdButtonKind.ghost,
            expand: true,
            onPressed: _saving ? null : () => _save(another: true),
          ),
      ],
    );
  }
}
