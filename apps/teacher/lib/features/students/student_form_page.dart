import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/money_repository.dart'
    show CollectInputError, parseFeeInput;
import '../../data/repos/profile_repository.dart';
import '../../data/repos/students_repository.dart';
import '../settings/settings_widgets.dart';
import '../subscription/upgrade_sheet.dart';
import 'private_schedule_editor.dart';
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
  });

  final StudentsAccess students;
  final GroupsAccess? groups;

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
      _groups = await widget.groups?.watchAll().first ?? const [];
    } on Object {
      // No group choice: the student stays without a group.
    }
    try {
      final row = await widget.profile?.watch().firstWhere((r) => r != null);
      _reasons = row?.billing.exemptionReasons ?? const [];
    } on Object {
      // No reasons: a free discount cannot be chosen until the profile loads.
    }
    if (mounted) setState(() => _ready = true);
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.studentId != null;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title ?? (editing ? 'تعديل طالب' : 'طالب جديد')),
      ),
      body: PermissionGate(
        perm: kEditStudents,
        child: _missing
            ? const Center(child: MdEmptyState(title: 'الطالب غير موجود'))
            : !_ready
            ? const Center(child: CircularProgressIndicator())
            : _StudentForm(
                students: widget.students,
                student: _student,
                groups: _groups,
                reasons: _reasons,
                prefill: widget.prefill,
                onCreate: widget.onCreate,
                planPreflight: widget.planPreflight,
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
    this.prefill,
    this.onCreate,
    this.planPreflight,
  });

  final StudentsAccess students;
  final StudentRow? student;
  final List<GroupEntry> groups;
  final List<ExemptionReason> reasons;
  final StudentDraft? prefill;
  final Future<void> Function(StudentDraft draft)? onCreate;
  final Future<PlanLimitInfo?> Function()? planPreflight;

  @override
  State<_StudentForm> createState() => _StudentFormState();
}

class _StudentFormState extends State<_StudentForm> {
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
  late String? _groupId = widget.student?.groupId;
  late StudentStatus _status = widget.student?.status ?? StudentStatus.active;
  // A registration that asked for an exemption starts as a free student with
  // that reason (when the profile knows it); the teacher can change it.
  late final String? _prefillReason =
      widget.reasons.any((r) => r.key == widget.prefill?.exemptionReason)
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
          _errors['discountValue'] = 'النسبة لا تزيد عن 100';
        } else {
          _discountAmount = v;
        }
      } on CollectInputError catch (e) {
        _errors['discountValue'] = e.message;
      }
    }
    if (_discount == DiscountType.free) {
      final known = widget.reasons.any((r) => r.key == _reason);
      if (!known) _errors['exemptionReason'] = 'اختر سبب الإعفاء';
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

  Future<void> _save() async {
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
      setState(() => _formError = null);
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
        );
        final onCreate = widget.onCreate;
        if (onCreate != null) {
          await onCreate(draft);
        } else {
          await widget.students.create(draft);
        }
        if (mounted) savedFeedback(context);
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
            exemptionKeys: {for (final r in widget.reasons) r.key},
          );
          if (mounted) savedFeedback(context);
        }
      }
    } on Object {
      if (mounted) {
        setState(
          () => _formError = 'تعذّر الحفظ. راجع البيانات وحاول مرة أخرى.',
        );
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
    DiscountType.none => 'بدون خصم',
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
          if (widget.reasons.isEmpty)
            Text(
              'مفيش أسباب إعفاء متسجلة. أضف أسباب من الإعدادات الأول.',
              key: const Key('noReasons'),
              style: MdType.caption.copyWith(color: c.warn),
            )
          else
            Wrap(
              spacing: MdSpace.s2,
              runSpacing: MdSpace.s2,
              children: [
                for (final r in widget.reasons)
                  ChoiceChip(
                    key: Key('reason:${r.key}'),
                    label: Text(r.label),
                    selected: _reason == r.key,
                    onSelected: (_) => setState(() {
                      _reason = r.key;
                      _errors.remove('exemptionReason');
                    }),
                  ),
              ],
            ),
          if (_errors['exemptionReason'] != null)
            Padding(
              padding: const EdgeInsetsDirectional.only(top: MdSpace.s1),
              child: Text(
                _errors['exemptionReason']!,
                key: const Key('exemptionError'),
                style: MdType.caption.copyWith(color: c.warn),
              ),
            ),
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
          ScheduleEditor(
            key: const Key('privateSchedule'),
            initial: _privateSchedule,
            onChanged: (items) => _privateSchedule = items,
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return FormList(
      children: [
        MdTextField(
          key: const Key('name'),
          label: 'اسم الطالب',
          controller: _name,
          error: _errors['name'],
        ),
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
        MdTextField(
          key: const Key('parentPhone'),
          label: 'موبايل ولي الأمر (اختياري)',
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
                  ChoiceChip(
                    key: const Key('group:none'),
                    label: const Text('بدون مجموعة'),
                    selected: _groupId == null,
                    onSelected: (_) => setState(() => _groupId = null),
                  ),
                  for (final g in widget.groups)
                    ChoiceChip(
                      key: Key('group:${g.group.id}'),
                      label: Text(g.group.name),
                      selected: _groupId == g.group.id,
                      onSelected: (_) => setState(() => _groupId = g.group.id),
                    ),
                ],
              ),
            ],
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
        _moneySection(context),
        MdTextField(
          key: const Key('notes'),
          label: 'ملاحظات (اختياري)',
          controller: _notes,
          error: _errors['notes'],
          maxLines: 3,
        ),
        if (_formError != null)
          Text(_formError!, style: MdType.bodyS.copyWith(color: c.warn)),
        SaveButton(onPressed: _saving ? null : _save, loading: _saving),
      ],
    );
  }
}
