import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/permission_gate.dart';
import '../../core/egypt_defaults.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/profile_repository.dart';
import '../settings/settings_widgets.dart';
import '../subscription/upgrade_sheet.dart';
import 'group_labels.dart';

/// Creates a group, or edits [groupId] (the group is read from the local table).
/// Needs `edit_groups`; fails closed.
class GroupFormPage extends StatefulWidget {
  const GroupFormPage({
    super.key,
    required this.groups,
    this.profile,
    this.groupId,
    this.planPreflight,
  });

  final GroupsAccess groups;

  /// Supplies the default subject (the teacher's first one).
  final ProfileAccess? profile;
  final String? groupId;

  /// Online check before a create is queued (suspended accounts only); non-null = refused.
  final Future<PlanLimitInfo?> Function()? planPreflight;

  @override
  State<GroupFormPage> createState() => _GroupFormPageState();
}

class _GroupFormPageState extends State<GroupFormPage> {
  GroupRow? _group;
  List<String> _subjects = const [];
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
      } on Object {
        _newColor = kGroupPalette.first;
      }
    }
    final p = widget.profile;
    if (p != null && id == null) {
      try {
        final row = await p.watch().first;
        _subjects = row?.subjects ?? const [];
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
      appBar: AppBar(title: Text(editing ? 'تعديل مجموعة' : 'مجموعة جديدة')),
      body: PermissionGate(
        perm: kEditGroups,
        child: _missing
            ? const Center(child: MdEmptyState(title: 'المجموعة غير موجودة'))
            : !_ready
            ? const Center(child: CircularProgressIndicator())
            : _GroupForm(
                groups: widget.groups,
                group: _group,
                subjects: _subjects,
                newColor: _newColor,
                planPreflight: widget.planPreflight,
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
    this.newColor,
    this.planPreflight,
  });

  final GroupsAccess groups;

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
    text: _moneyText(widget.group?.pricePerSession),
  );
  final _time = TextEditingController();
  final _duration = TextEditingController(text: '60');
  final _location = TextEditingController();

  late String? _grade = widget.group?.gradeYear;
  late String _billing = widget.group?.billingMode == BillingMode.perSession
      ? 'per_session'
      : 'monthly';
  late bool _online = widget.group?.isOnline ?? false;
  late String? _color = widget.group == null
      ? widget.newColor
      : widget.group!.color;
  late List<ScheduleItem> _schedule = List.of(widget.group?.schedule ?? []);
  String _day = kScheduleDays.first;

  final _errors = <String, String>{};
  String? _slotError;
  bool _saving = false;
  String? _formError;

  static String _moneyText(Money? m) => m == null || m.piastres == 0
      ? ''
      : m.toWire().replaceAll(RegExp(r'\.00$'), '');

  @override
  void dispose() {
    for (final c in [
      _name,
      _subject,
      _max,
      _month,
      _session,
      _time,
      _duration,
      _location,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  void _addSlot() {
    final time = _normalTime(_time.text);
    final mins = int.tryParse(normalizeDigits(_duration.text).trim());
    if (time == null) {
      setState(() => _slotError = 'اكتب الوقت بصيغة 17:00');
      return;
    }
    if (mins == null || mins < 15 || mins > 480) {
      setState(() => _slotError = 'المدة من 15 إلى 480 دقيقة');
      return;
    }
    if (_schedule.length >= 14) {
      setState(() => _slotError = 'الحد الأقصى 14 موعدًا');
      return;
    }
    final loc = _location.text.trim();
    if (loc.length > 100) {
      setState(() => _slotError = 'المكان طويل جدًا');
      return;
    }
    setState(() {
      _schedule = [
        ..._schedule,
        ScheduleItem(
          day: _day,
          time: time,
          durationMinutes: mins,
          location: loc.isEmpty ? null : loc,
        ),
      ];
      _slotError = null;
      _time.clear();
      _location.clear();
    });
  }

  /// `HH:MM` for 5:00 / 17:00 / Arabic digits; null when it is not a time.
  static String? _normalTime(String raw) {
    final m = RegExp(
      r'^(\d{1,2}):(\d{2})$',
    ).firstMatch(normalizeDigits(raw).trim());
    if (m == null) return null;
    final h = int.parse(m.group(1)!);
    final min = int.parse(m.group(2)!);
    if (h > 23 || min > 59) return null;
    return '${h.toString().padLeft(2, '0')}:${m.group(2)}';
  }

  Money? _money(TextEditingController c, String key) {
    final t = c.text.trim();
    if (t.isEmpty) return null;
    final m = Money.tryParseInput(t);
    if (m == null) _errors[key] = 'اكتب مبلغًا صحيحًا';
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
    if (_grade == null) _errors['grade'] = 'اختر الصف';
    int? max;
    final maxText = normalizeDigits(_max.text).trim();
    if (maxText.isNotEmpty) {
      max = int.tryParse(maxText);
      if (max == null || max < 1 || max > 10000) {
        _errors['max'] = 'العدد من 1 إلى 10000';
      }
    }
    final month = _money(_month, 'month');
    final session = _money(_session, 'session');
    if (_errors.isNotEmpty) {
      setState(() => _formError = null);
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
        await widget.groups.create(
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
            isOnline: _online,
            color: _color,
          ),
        );
        if (mounted) savedFeedback(context);
      } else {
        final fields = <String, dynamic>{
          if (name != g.name) 'name': name,
          if (subject != g.subject) 'subject': subject,
          if (grade != g.gradeYear) 'gradeYear': grade,
          if (stage != g.stage.wire) 'stage': stage,
          if (!_sameSchedule(_schedule, g.schedule)) 'schedule': _schedule,
          if (max != null && max != g.maxStudents) 'maxStudents': max,
          if (_billing != g.billingMode.wire) 'billingMode': _billing,
          if ((month ?? Money.zero) != (g.pricePerMonth ?? Money.zero))
            'pricePerMonth': month ?? Money.zero,
          if ((session ?? Money.zero) != (g.pricePerSession ?? Money.zero))
            'pricePerSession': session ?? Money.zero,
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
        setState(
          () => _formError = 'تعذّر الحفظ. راجع البيانات وحاول مرة أخرى.',
        );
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
          body: 'سيتم حذف «${g.name}» من القائمة.',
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
      if (mounted) context.pop();
    } on Object {
      if (mounted) {
        setState(() {
          _saving = false;
          _formError = 'تعذّر الحذف. حاول مرة أخرى.';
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
    return FormList(
      children: [
        MdTextField(
          key: const Key('name'),
          label: 'اسم المجموعة',
          controller: _name,
          error: _errors['name'],
          maxLength: 200,
        ),
        MdTextField(
          key: const Key('subject'),
          label: 'المادة',
          controller: _subject,
          error: _errors['subject'],
          maxLength: 100,
        ),
        if (widget.subjects.length > 1)
          Wrap(
            spacing: MdSpace.s2,
            children: [
              for (final s in widget.subjects)
                ActionChip(
                  label: Text(s),
                  onPressed: () => setState(() => _subject.text = s),
                ),
            ],
          ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SectionTitle('الصف'),
            const SizedBox(height: MdSpace.s2),
            Wrap(
              spacing: MdSpace.s2,
              runSpacing: MdSpace.s2,
              children: [
                for (final e in EgyptDefaults.grades.entries)
                  ChoiceChip(
                    label: Text(e.value),
                    selected: _grade == e.key,
                    onSelected: (_) => setState(() => _grade = e.key),
                  ),
              ],
            ),
            if (_errors['grade'] != null)
              Padding(
                padding: const EdgeInsetsDirectional.only(top: MdSpace.s1),
                child: Text(
                  _errors['grade']!,
                  style: MdType.caption.copyWith(color: c.warn),
                ),
              ),
          ],
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SectionTitle('طريقة المحاسبة'),
            const SizedBox(height: MdSpace.s2),
            Wrap(
              spacing: MdSpace.s2,
              children: [
                ChoiceChip(
                  label: const Text('شهري'),
                  selected: _billing == 'monthly',
                  onSelected: (_) => setState(() => _billing = 'monthly'),
                ),
                ChoiceChip(
                  label: const Text('بالحصة'),
                  selected: _billing == 'per_session',
                  onSelected: (_) => setState(() => _billing = 'per_session'),
                ),
              ],
            ),
          ],
        ),
        MdTextField(
          key: const Key('pricePerMonth'),
          label: 'سعر الشهر (${EgyptDefaults.currencyLabel})',
          controller: _month,
          error: _errors['month'],
          keyboardType: TextInputType.number,
          inputFormatters: money,
        ),
        MdTextField(
          key: const Key('pricePerSession'),
          label: 'سعر الحصة (${EgyptDefaults.currencyLabel})',
          controller: _session,
          error: _errors['session'],
          keyboardType: TextInputType.number,
          inputFormatters: money,
        ),
        MdTextField(
          key: const Key('maxStudents'),
          label: 'أقصى عدد للطلاب (اختياري)',
          controller: _max,
          error: _errors['max'],
          keyboardType: TextInputType.number,
        ),
        SwitchListTile(
          key: const Key('isOnline'),
          contentPadding: EdgeInsets.zero,
          title: const Text('مجموعة أونلاين'),
          value: _online,
          onChanged: (v) => setState(() => _online = v),
        ),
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
                              groupAccent(_color, widget.group?.id ?? '').color,
                            ),
                    onTap: () => setState(() => _color = hex),
                  ),
              ],
            ),
          ],
        ),
        _scheduleEditor(context),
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

  Widget _scheduleEditor(BuildContext context) {
    final c = MdColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('المواعيد الأسبوعية'),
        const SizedBox(height: MdSpace.s2),
        for (var i = 0; i < _schedule.length; i++)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('${kDayLabels[_schedule[i].day]} ${_schedule[i].time}'),
            subtitle: Text(
              [
                '${_schedule[i].durationMinutes} دقيقة',
                if (_schedule[i].location != null) _schedule[i].location!,
              ].join(' · '),
            ),
            trailing: IconButton(
              key: Key('removeSlot$i'),
              tooltip: 'حذف الموعد',
              icon: const Icon(Icons.close),
              onPressed: () =>
                  setState(() => _schedule = [..._schedule]..removeAt(i)),
            ),
          ),
        Wrap(
          spacing: MdSpace.s2,
          runSpacing: MdSpace.s2,
          children: [
            for (final d in kScheduleDays)
              ChoiceChip(
                label: Text(kDayLabels[d]!),
                selected: _day == d,
                onSelected: (_) => setState(() => _day = d),
              ),
          ],
        ),
        const SizedBox(height: MdSpace.s2),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: MdTextField(
                key: const Key('slotTime'),
                label: 'الوقت (17:00)',
                controller: _time,
                keyboardType: TextInputType.datetime,
                textDirection: TextDirection.ltr,
              ),
            ),
            const SizedBox(width: MdSpace.s2),
            Expanded(
              child: MdTextField(
                key: const Key('slotDuration'),
                label: 'المدة بالدقائق',
                controller: _duration,
                keyboardType: TextInputType.number,
              ),
            ),
          ],
        ),
        const SizedBox(height: MdSpace.s2),
        MdTextField(
          key: const Key('slotLocation'),
          label: 'المكان (اختياري)',
          controller: _location,
          maxLength: 100,
        ),
        if (_slotError != null)
          Padding(
            padding: const EdgeInsetsDirectional.only(top: MdSpace.s1),
            child: Text(
              _slotError!,
              style: MdType.caption.copyWith(color: c.warn),
            ),
          ),
        const SizedBox(height: MdSpace.s2),
        MdButton(
          key: const Key('addSlot'),
          label: 'إضافة موعد',
          kind: MdButtonKind.ghost,
          icon: Icons.add,
          onPressed: _addSlot,
        ),
      ],
    );
  }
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
