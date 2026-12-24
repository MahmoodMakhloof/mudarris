import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/permission_gate.dart';
import '../../core/egypt_defaults.dart';
import '../../core/pick_sheets.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/profile_repository.dart';
import '../money/class_account.dart';
import '../money/money_labels.dart' show egp;
import '../settings/billing_form.dart';
import '../settings/settings_widgets.dart';
import '../subscription/upgrade_sheet.dart';
import 'group_labels.dart';
import 'week_slots.dart';

/// Creates a group, or edits [groupId] (the group is read from the local table).
/// Needs `edit_groups`; fails closed.
class GroupFormPage extends StatefulWidget {
  const GroupFormPage({
    super.key,
    required this.groups,
    this.profile,
    this.groupId,
    this.planPreflight,
    this.onAddStudents,
    this.onDeleted,
  });

  final GroupsAccess groups;

  /// Leaves for the list once the group is gone; its own page has nothing left
  /// to show.
  final VoidCallback? onDeleted;

  /// Supplies the teacher's subjects and grades, so the form only offers those.
  final ProfileAccess? profile;

  /// Opens a new student in the group just made (null: not offered).
  final void Function(String groupId)? onAddStudents;
  final String? groupId;

  /// Online check before a create is queued (suspended accounts only); non-null = refused.
  final Future<PlanLimitInfo?> Function()? planPreflight;

  @override
  State<GroupFormPage> createState() => _GroupFormPageState();
}

class _GroupFormPageState extends State<GroupFormPage> {
  GroupRow? _group;
  List<String> _subjects = const [];
  List<String> _grades = const [];
  Set<String> _names = const {};
  String? _newColor;
  bool _ready = false;
  bool _missing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final id = widget.groupId;
    if (id != null) {
      try {
        final all = await widget.groups.watchAll().first;
        final hit = all.where((e) => e.group.id == id);
        if (hit.isEmpty) {
          if (mounted) setState(() => _missing = true);
          return;
        }
        _group = hit.first.group;
      } on Object {
        if (mounted) setState(() => _missing = true);
        return;
      }
    }
    if (id == null) {
      try {
        final all = await widget.groups.watchAll().first;
        _newColor = nextGroupColor([for (final e in all) e.group]);
        _names = {for (final e in all) e.group.name};
      } on Object {
        _newColor = kGroupPalette.first;
      }
    }
    final p = widget.profile;
    if (p != null) {
      try {
        final row = await p.watch().first;
        _subjects = row?.subjects ?? const [];
        _grades = row?.gradesTaught ?? const [];
      } on Object {
        // No default subject: the field starts empty.
      }
    }
    if (mounted) setState(() => _ready = true);
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.groupId != null;
    return Scaffold(
      appBar: MdAppBar(
        title: editing ? 'تعديل مجموعة' : 'مجموعة جديدة',
        section: MdSection.attendance,
      ),
      body: PermissionGate(
        perm: kEditGroups,
        child: _missing
            ? const Center(child: MdEmptyState(title: 'المجموعة مش موجودة'))
            : !_ready
            ? const Center(child: CircularProgressIndicator())
            : _GroupForm(
                groups: widget.groups,
                group: _group,
                subjects: _subjects,
                grades: _grades,
                names: _names,
                newColor: _newColor,
                planPreflight: widget.planPreflight,
                onAddStudents: widget.onAddStudents,
                onDeleted: widget.onDeleted,
              ),
      ),
    );
  }
}

class _GroupForm extends StatefulWidget {
  const _GroupForm({
    required this.groups,
    required this.group,
    required this.subjects,
    required this.grades,
    required this.names,
    this.newColor,
    this.planPreflight,
    this.onAddStudents,
    this.onDeleted,
  });

  final GroupsAccess groups;
  final void Function(String groupId)? onAddStudents;
  final VoidCallback? onDeleted;

  /// The grades the teacher teaches; empty offers all twelve.
  final List<String> grades;

  /// The names other groups have.
  final Set<String> names;

  /// The colour a new group starts with.
  final String? newColor;
  final GroupRow? group;
  final List<String> subjects;
  final Future<PlanLimitInfo?> Function()? planPreflight;

  @override
  State<_GroupForm> createState() => _GroupFormState();
}

class _GroupFormState extends State<_GroupForm> {
  late final _name = TextEditingController(text: widget.group?.name ?? '');
  late final _subject = TextEditingController(
    text:
        widget.group?.subject ??
        (widget.subjects.isEmpty ? '' : widget.subjects.first),
  );
  late final _max = TextEditingController(
    text: widget.group?.maxStudents?.toString() ?? '',
  );
  late final _month = TextEditingController(
    text: _moneyText(widget.group?.pricePerMonth),
  );
  late final _session = TextEditingController(
    text: _moneyText(
      classesPrice(widget.group?.pricePerSession ?? Money.zero, _lot),
    ),
  );

  /// By the class: how many are paid at once. The price is typed for that many.
  late int _together = widget.group?.sessionsPerPayment ?? 1;
  late bool _chargeAbsence = widget.group?.chargeAbsence ?? false;

  /// How many classes the price in the box is for.
  int get _lot => _billing == 'monthly' ? 1 : _together;

  /// What is typed stays the same price: 50 for a class is 400 for 8.
  void _pay({String? billing, int? together}) => setState(() {
    final was = _lot;
    final typed = Money.tryParseInput(_session.text);
    _billing = billing ?? _billing;
    _together = together ?? _together;
    if (typed == null || _lot == was) return;
    _session.text = _moneyText(classesPrice(classPriceOf(typed, was), _lot));
  });

  /// A teacher of one grade is not asked which.
  late String? _grade =
      widget.group?.gradeYear ??
      (widget.group == null && widget.grades.length == 1
          ? widget.grades.single
          : null);
  late String _billing = widget.group?.billingMode == BillingMode.perSession
      ? 'per_session'
      : 'monthly';
  late bool _online = widget.group?.isOnline ?? false;
  late String? _color = widget.group == null
      ? widget.newColor
      : widget.group!.color;
  late List<ScheduleItem> _schedule = List.of(widget.group?.schedule ?? []);

  /// The teacher typed a name, so it no longer follows the grade and the days.
  late bool _named = widget.group != null;
  late bool _allGrades =
      widget.grades.isEmpty ||
      (_grade != null && !widget.grades.contains(_grade));
  bool _more = false;

  final _errors = <String, String>{};
  bool _saving = false;
  String? _formError;

  @override
  void initState() {
    super.initState();
    _suggestName();
  }

  static String _moneyText(Money? m) => m == null || m.piastres == 0
      ? ''
      : m.toWire().replaceAll(RegExp(r'\.00$'), '');

  @override
  void dispose() {
    for (final c in [_name, _subject, _max, _month, _session]) {
      c.dispose();
    }
    super.dispose();
  }

  /// Names the group from its grade and days until the teacher types a name.
  void _suggestName() {
    if (_named) return;
    _name.text = suggestGroupName(_grade, _schedule, taken: widget.names);
    if (_name.text.isNotEmpty) _errors.remove('name');
  }

  Money? _money(TextEditingController c, String key) {
    final t = c.text.trim();
    if (t.isEmpty) return null;
    final m = Money.tryParseInput(t);
    if (m == null) _errors[key] = 'اكتب مبلغ صحيح';
    return m;
  }

  Future<void> _save() async {
    _errors.clear();
    final name = _name.text.trim();
    final subject = _subject.text.trim();
    if (name.isEmpty) _errors['name'] = 'اكتب اسم المجموعة';
    if (name.length > 200) _errors['name'] = 'الاسم طويل جدًا';
    if (subject.isEmpty) _errors['subject'] = 'اكتب المادة';
    if (subject.length > 100) _errors['subject'] = 'اسم المادة طويل جدًا';
    if (_grade == null) _errors['grade'] = 'اختار الصف';
    int? max;
    final maxText = normalizeDigits(_max.text).trim();
    if (maxText.isNotEmpty) {
      max = int.tryParse(maxText);
      if (max == null || max < 1 || max > 10000) {
        _errors['max'] = 'العدد من 1 لـ 10000';
      }
    }
    final month = _money(_month, 'month');
    final typed = _money(_session, 'session');
    final session = typed == null ? null : classPriceOf(typed, _lot);
    if (_errors.isNotEmpty) {
      setState(() {
        _formError = null;
        _more = _more || _errors.keys.any(_folded);
      });
      showFirstError(context);
      return;
    }
    final grade = _grade!;
    final stage = EgyptDefaults.stageOf(grade);
    setState(() {
      _saving = true;
      _formError = null;
    });
    try {
      final g = widget.group;
      if (g == null) {
        final refused = await widget.planPreflight?.call();
        if (refused != null) {
          if (mounted) await UpgradeSheet.show(context, refused);
          return;
        }
        final id = await widget.groups.create(
          GroupDraft(
            name: name,
            subject: subject,
            stage: stage,
            gradeYear: grade,
            schedule: _schedule,
            maxStudents: max,
            billingMode: _billing,
            pricePerMonth: month ?? Money.zero,
            pricePerSession: session ?? Money.zero,
            sessionsPerPayment: _lot,
            chargeAbsence: _billing != 'monthly' && _chargeAbsence,
            isOnline: _online,
            color: _color,
          ),
        );
        if (mounted) {
          final add = widget.onAddStudents;
          savedFeedback(
            context,
            action: add == null
                ? null
                : SnackBarAction(label: 'ضيف طلابها', onPressed: () => add(id)),
          );
        }
      } else {
        final fields = <String, dynamic>{
          if (name != g.name) 'name': name,
          if (subject != g.subject) 'subject': subject,
          if (grade != g.gradeYear) 'gradeYear': grade,
          if (stage != g.stage.wire) 'stage': stage,
          if (!_sameSchedule(_schedule, g.schedule)) 'schedule': _schedule,
          if (max != g.maxStudents) 'maxStudents': max,
          if (_billing != g.billingMode.wire) 'billingMode': _billing,
          if ((month ?? Money.zero) != (g.pricePerMonth ?? Money.zero))
            'pricePerMonth': month ?? Money.zero,
          if ((session ?? Money.zero) != (g.pricePerSession ?? Money.zero))
            'pricePerSession': session ?? Money.zero,
          if (_together != g.sessionsPerPayment)
            'sessionsPerPayment': _together,
          if (_chargeAbsence != g.chargeAbsence)
            'chargeAbsence': _chargeAbsence,
          if (_online != g.isOnline) 'isOnline': _online,
          if (_color != g.color) 'color': _color,
        };
        if (fields.isEmpty) {
          noChangesFeedback(context);
        } else {
          await widget.groups.patch(g.id, fields);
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

  static bool _sameSchedule(List<ScheduleItem> a, List<ScheduleItem> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final x = a[i];
      final y = b[i];
      if (x.day != y.day ||
          x.time != y.time ||
          x.durationMinutes != y.durationMinutes ||
          (x.location ?? '') != (y.location ?? '')) {
        return false;
      }
    }
    return true;
  }

  Future<void> _delete() async {
    final g = widget.group;
    if (g == null) return;
    final ok = await showDialog<bool>(
      context: context,
      barrierColor: MdColors.of(context).scrim,
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        child: MdDialog(
          title: 'حذف المجموعة؟',
          body: '«${g.name}» هتتشال من القايمة.',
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
      await widget.groups.delete(g.id);
      if (!mounted) return;
      final done = widget.onDeleted;
      done == null ? context.pop() : done();
    } on Object {
      if (mounted) {
        setState(() {
          _saving = false;
          _formError = 'متحذفش. جرّب تاني.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final money = [
      FilteringTextInputFormatter.allow(RegExp(r'[0-9\u0660-\u0669.,\u066B]')),
    ];
    final monthly = _billing == 'monthly';
    final priceMonth = MdTextField(
      key: const Key('pricePerMonth'),
      label: monthly
          ? 'سعر الشهر (${EgyptDefaults.currencyLabel})'
          : 'سعر الشهر (اختياري)',
      controller: _month,
      error: _errors['month'],
      keyboardType: TextInputType.number,
      inputFormatters: money,
    );
    final priceSession = MdTextField(
      key: const Key('pricePerSession'),
      label: monthly
          ? 'سعر الحصة (اختياري)'
          : _together == 1
          ? 'سعر الحصة (${EgyptDefaults.currencyLabel})'
          : 'سعر ${theClassesAr(_together)} (${EgyptDefaults.currencyLabel})',
      controller: _session,
      error: _errors['session'],
      keyboardType: TextInputType.number,
      inputFormatters: money,
      onChanged: (_) => setState(() {}),
    );
    return FormList(
      children: [
        if (!_folded('subject')) _subjectField(),
        _gradePicker(c),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SectionTitle('أيام الحصة'),
            const SizedBox(height: MdSpace.s2),
            WeekSlots(
              initial: _schedule,
              onChanged: (items) => setState(() {
                _schedule = items;
                _suggestName();
              }),
            ),
          ],
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SectionTitle('الحساب'),
            const SizedBox(height: MdSpace.s2),
            BillingModeCells(
              value: monthly ? BillingMode.monthly : BillingMode.perSession,
              onChanged: (m) => _pay(billing: m.wire),
            ),
            const SizedBox(height: MdSpace.s3),
            if (monthly) priceMonth else ..._byClass(c, priceSession),
          ],
        ),
        MdTextField(
          key: const Key('name'),
          label: 'اسم المجموعة',
          hint: 'مثلًا: تالتة ثانوي، السبت',
          controller: _name,
          error: _errors['name'],
          maxLength: 200,
          onChanged: (v) => _named = v.trim().isNotEmpty,
        ),
        FormMore(
          open: _more,
          onToggle: () => setState(() => _more = !_more),
          note: 'اللون، أقصى عدد، أونلاين',
          children: [
            if (_folded('subject')) _subjectField(),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SectionTitle('اللون'),
                const SizedBox(height: MdSpace.s2),
                Wrap(
                  spacing: MdSpace.s2,
                  runSpacing: MdSpace.s2,
                  children: [
                    for (final hex in kGroupPalette)
                      _Swatch(
                        keyValue: hex,
                        color: hexToColor(hex),
                        selected:
                            hex == _color ||
                            hex ==
                                colorToHex(
                                  groupAccent(
                                    _color,
                                    widget.group?.id ?? '',
                                  ).color,
                                ),
                        onTap: () => setState(() => _color = hex),
                      ),
                  ],
                ),
              ],
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: MdSpace.s1,
              children: [
                MdTextField(
                  key: const Key('maxStudents'),
                  label: 'أقصى عدد للطلاب (اختياري)',
                  controller: _max,
                  error: _errors['max'],
                  hint: 'من غير حد',
                  keyboardType: TextInputType.number,
                ),
                Text(
                  'لما العدد يكتمل، صفحتك بتقول «مكتملة» ومحدش يطلبها.',
                  style: MdType.bodyS.copyWith(color: c.textMuted),
                ),
              ],
            ),
            if (monthly) priceSession else priceMonth,
            SwitchListTile(
              key: const Key('isOnline'),
              contentPadding: EdgeInsets.zero,
              title: const Text('مجموعة أونلاين'),
              value: _online,
              onChanged: (v) => setState(() => _online = v),
            ),
          ],
        ),
        if (_formError != null)
          Text(_formError!, style: MdType.body.copyWith(color: c.warn)),
        SaveButton(onPressed: _saving ? null : _save, loading: _saving),
        if (widget.group != null)
          MdButton(
            key: const Key('deleteGroup'),
            label: 'حذف المجموعة',
            kind: MdButtonKind.danger,
            expand: true,
            onPressed: _saving ? null : _delete,
          ),
      ],
    );
  }

  /// How a group that pays by the class pays: how many at once, for how much, and whether a missed one counts.
  List<Widget> _byClass(MdColors c, Widget price) {
    final typed = Money.tryParseInput(_session.text);
    final one = typed == null ? Money.zero : classPriceOf(typed, _together);
    return [
      Text(
        'الطالب بيدفع كام حصة مع بعض؟',
        style: MdType.body.copyWith(color: c.text),
      ),
      const SizedBox(height: MdSpace.s2),
      Row(
        spacing: MdSpace.s2,
        children: [
          for (final n in {1, 4, 8, 12, _together}.toList()..sort())
            Expanded(
              child: PickCell(
                key: Key('together:$n'),
                label: n == 1 ? 'واحدة' : '$n',
                semanticLabel: n == 1 ? 'كل حصة لوحدها' : classesAr(n),
                section: MdSection.money,
                selected: _together == n,
                onTap: () => _pay(together: n),
              ),
            ),
        ],
      ),
      const SizedBox(height: MdSpace.s3),
      price,
      const SizedBox(height: MdSpace.s2),
      Text(
        _together == 1
            ? 'اللي يدفع مقدم، حصصه بتتخصم لوحدها، وبتشوف باقي له كام حصة.'
            : [
                if (one.piastres > 0) 'الحصة بـ ${egp(one)}.',
                'كل حصة بتتخصم لوحدها، وبتشوف كل طالب باقي له كام حصة.',
              ].join(' '),
        key: const Key('byClassNote'),
        style: MdType.bodyS.copyWith(color: c.textMuted),
      ),
      SwitchListTile(
        key: const Key('chargeAbsence'),
        contentPadding: EdgeInsets.zero,
        title: const Text('الغياب بيتحسب'),
        subtitle: const Text('الحصة اللي يغيبها بتتخصم زي اللي حضرها'),
        value: _chargeAbsence,
        onChanged: (v) => setState(() => _chargeAbsence = v),
      ),
    ];
  }

  /// Whether [field] is under «تفاصيل أكتر»: the subject only when the teacher has one and this is it.
  bool _folded(String field) => switch (field) {
    'max' => true,
    'month' => _billing != 'monthly',
    'session' => _billing == 'monthly',
    'subject' =>
      widget.subjects.length == 1 && _subject.text == widget.subjects.single,
    _ => false,
  };

  Widget _subjectField() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (widget.subjects.length > 1) ...[
        const SectionTitle('المادة'),
        const SizedBox(height: MdSpace.s2),
        Wrap(
          spacing: MdSpace.s2,
          runSpacing: MdSpace.s2,
          children: [
            for (final s in widget.subjects)
              ChoiceChip(
                key: Key('subject:$s'),
                label: Text(s),
                selected: _subject.text == s,
                onSelected: (_) => setState(() => _subject.text = s),
              ),
          ],
        ),
      ],
      if (!widget.subjects.contains(_subject.text) ||
          widget.subjects.length == 1) ...[
        if (widget.subjects.length > 1) const SizedBox(height: MdSpace.s2),
        MdTextField(
          key: const Key('subject'),
          label: 'المادة',
          controller: _subject,
          error: _errors['subject'],
          maxLength: 100,
        ),
      ],
    ],
  );

  void _setGrade(String grade) => setState(() {
    _grade = grade;
    _errors.remove('grade');
    _suggestName();
  });

  Widget _gradePicker(MdColors c) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SectionTitle('الصف'),
      const SizedBox(height: MdSpace.s2),
      if (_allGrades)
        GradeCells(
          selected: {?_grade},
          section: MdSection.attendance,
          onTap: _setGrade,
        )
      else
        Wrap(
          spacing: MdSpace.s2,
          runSpacing: MdSpace.s2,
          children: [
            for (final g in widget.grades)
              ChoiceChip(
                key: Key('grade:$g'),
                label: Text(EgyptDefaults.gradeSpoken(g)),
                selected: _grade == g,
                onSelected: (_) => _setGrade(g),
              ),
            ActionChip(
              key: const Key('allGrades'),
              label: const Text('صف تاني'),
              onPressed: () => setState(() => _allGrades = true),
            ),
          ],
        ),
      if (_errors['grade'] case final e?) FieldError(e),
    ],
  );
}

class _Swatch extends StatelessWidget {
  const _Swatch({
    required this.keyValue,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String keyValue;
  final Color? color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    label: 'لون $keyValue',
    child: InkResponse(
      key: Key('color:$keyValue'),
      onTap: onTap,
      child: AnimatedContainer(
        duration: mdDuration(context, MdMotion.base),
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(selected ? 22 : 13),
        ),
        child: AnimatedScale(
          scale: selected ? 1 : 0,
          duration: mdDuration(context, MdMotion.base),
          curve: Curves.easeOutBack,
          child: const Icon(Icons.check_rounded, color: MdPalette.paper),
        ),
      ),
    ),
  );
}
