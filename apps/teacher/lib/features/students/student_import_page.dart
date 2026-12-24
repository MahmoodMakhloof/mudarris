import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mudarris_api/mudarris_api.dart' show GroupRow;
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/permission_gate.dart';
import '../../core/count_label.dart';
import '../../core/pick_sheets.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/profile_repository.dart';
import '../../data/repos/students_repository.dart';
import '../settings/settings_widgets.dart';
import '../subscription/plan_preflight.dart';
import '../subscription/upgrade_sheet.dart';
import 'start_month.dart';
import 'student_lines.dart';

/// Many students at once: the teacher types or pastes a list, one to a line, and sees who will be added before saving.
/// Needs `edit_students`; fails closed.
class StudentImportPage extends StatefulWidget {
  const StudentImportPage({
    super.key,
    required this.students,
    this.groups,
    this.profile,
    this.groupId,
    this.room,
  });

  final StudentsAccess students;
  final GroupsAccess? groups;

  /// Where the day and the half-month rule come from: which month the fees start with.
  final ProfileAccess? profile;

  /// The group they join.
  final String? groupId;

  /// How many still fit in the plan; null when unknown or without a limit.
  final Future<StudentRoom?> Function()? room;

  @override
  State<StudentImportPage> createState() => _StudentImportPageState();
}

class _StudentImportPageState extends State<StudentImportPage> {
  final _text = TextEditingController();
  List<GroupEntry> _groups = const [];
  List<String> _existing = const [];
  late String? _groupId = widget.groupId;
  bool _parentFirst = true;
  StartMonths? _months;
  StartMonth? _start;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    StartMonths.load(widget.profile).then((m) {
      if (mounted) setState(() => _months = m);
    });
    widget.groups?.watchAll().first.then((g) {
      if (!mounted) return;
      setState(() {
        _groups = [
          for (final e in g)
            if (e.group.status.wire == 'active') e,
        ];
        if (_groupId == null && _groups.length == 1) {
          _groupId = _groups.single.group.id;
        }
      });
      _readNames();
    });
    _readNames();
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  /// Who is in the group already, so nobody is added twice.
  Future<void> _readNames() async {
    final list = await widget.students.watch(groupId: _groupId).first;
    if (mounted) {
      setState(() => _existing = [for (final e in list) e.student.name]);
    }
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty || !mounted) return;
    final had = _text.text.trimRight();
    setState(() => _text.text = had.isEmpty ? text : '$had\n$text');
  }

  GroupRow? get _group => groupOf(_groups, _groupId);
  bool get _asksStart => _months != null && StartMonthField.asksFor(_group);

  Future<void> _save(List<StudentLine> lines) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    var done = 0;
    try {
      final room = await widget.room?.call();
      if (room != null && lines.length > room.left) {
        if (!mounted) return;
        setState(
          () => _error = room.left == 0
              ? 'مفيش مكان لطلاب جداد في باقتك.'
              : 'باقتك فاضل فيها مكان لـ${studentsAr(room.left)} بس.',
        );
        await UpgradeSheet.show(context, room.info);
        return;
      }
      final months = _asksStart ? _months : null;
      final joinDate = months?.joinDate(_start ?? months.forList);
      for (final l in lines) {
        final first = l.phones.firstOrNull;
        final second = l.phones.elementAtOrNull(1);
        await widget.students.create(
          StudentDraft(
            name: l.name,
            groupId: _groupId,
            parentPhone: _parentFirst ? first : second,
            phone: _parentFirst ? second : first,
            joinDate: joinDate,
          ),
        );
        done++;
      }
      if (mounted) savedFeedback(context, message: 'اتضاف ${studentsAr(done)}');
    } on Object {
      if (mounted) {
        setState(
          () => _error = done == 0
              ? 'متحفظش. جرّب تاني.'
              : 'اتضاف ${studentsAr(done)}، والباقي لأ. جرّب تاني.',
        );
        await _readNames();
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const MdAppBar(
      title: 'إضافة قايمة طلاب',
      section: MdSection.people,
    ),
    body: PermissionGate(
      perm: kEditStudents,
      child: Builder(builder: _form),
    ),
  );

  Widget _form(BuildContext context) {
    final c = MdColors.of(context);
    final lines = parseStudentLines(_text.text, existing: _existing);
    final good = [
      for (final l in lines)
        if (l.ok) l,
    ];
    return FormList(
      children: [
        if (_groups.isNotEmpty)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SectionTitle('المجموعة'),
              const SizedBox(height: MdSpace.s2),
              Wrap(
                spacing: MdSpace.s2,
                runSpacing: MdSpace.s2,
                children: [
                  for (final g in _groups)
                    MdChip(
                      key: Key('group:${g.group.id}'),
                      label: g.group.name,
                      color: groupAccent(g.group.color, g.group.id).color,
                      selected: _groupId == g.group.id,
                      onTap: () {
                        setState(
                          () => _groupId = _groupId == g.group.id
                              ? null
                              : g.group.id,
                        );
                        _readNames();
                      },
                    ),
                ],
              ),
            ],
          ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MdTextField(
              key: const Key('studentLines'),
              label: 'كل طالب في سطر: الاسم وبعده الموبايل',
              hint: 'أحمد علي 01012345678\nمنى سعيد 01112345678',
              controller: _text,
              maxLines: 7,
              keyboardType: TextInputType.multiline,
              onChanged: (_) => setState(() => _error = null),
            ),
            const SizedBox(height: MdSpace.s2),
            MdButton(
              key: const Key('pasteLines'),
              label: 'لصق من Excel أو واتساب',
              icon: Icons.content_paste_rounded,
              kind: MdButtonKind.ghost,
              dense: true,
              expand: true,
              onPressed: _saving ? null : _paste,
            ),
          ],
        ),
        if (lines.any((l) => l.phones.isNotEmpty))
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SectionTitle('الموبايل بتاع مين؟'),
              const SizedBox(height: MdSpace.s2),
              Row(
                children: [
                  for (final (parent, label) in const [
                    (true, 'ولي الأمر'),
                    (false, 'الطالب'),
                  ]) ...[
                    if (!parent) const SizedBox(width: MdSpace.s2),
                    Expanded(
                      child: PickCell(
                        key: Key(parent ? 'phoneOfParent' : 'phoneOfStudent'),
                        label: label,
                        section: MdSection.people,
                        selected: _parentFirst == parent,
                        onTap: () => setState(() => _parentFirst = parent),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        if (good.isNotEmpty && _asksStart)
          StartMonthField(
            months: _months!,
            value: _start ?? _months!.forList,
            price: _group!.pricePerMonth,
            many: true,
            onChanged: (s) => setState(() => _start = s),
          ),
        if (_error != null)
          Text(
            _error!,
            key: const Key('importError'),
            style: MdType.bodyStrong.copyWith(color: c.warn),
          ),
        SaveButton(
          label: good.isEmpty ? 'ضيف الطلاب' : 'ضيف ${studentsAr(good.length)}',
          loading: _saving,
          onPressed: good.isEmpty || _saving ? null : () => _save(good),
        ),
        if (lines.isNotEmpty)
          MdListGroup(
            children: [
              for (final l in lines)
                MdListRow(
                  title: l.name.isEmpty ? '—' : l.name,
                  subtitle: l.phones.isEmpty
                      ? 'من غير موبايل'
                      : l.phones.take(2).join('، '),
                  trailing: l.ok
                      ? Icon(Icons.check_rounded, color: c.ok)
                      : MdPill(label: l.problem!, tone: MdPillTone.warn),
                ),
            ],
          ),
      ],
    );
  }
}
