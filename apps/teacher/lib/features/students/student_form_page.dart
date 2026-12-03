import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/students_repository.dart';
import '../settings/settings_widgets.dart';
import 'tabs/profile_tab.dart' show kEditStudents, statusLabel;

/// Creates a student, or edits [studentId] (read from the local table). Needs
/// `edit_students`; fails closed.
class StudentFormPage extends StatefulWidget {
  const StudentFormPage({
    super.key,
    required this.students,
    this.groups,
    this.studentId,
  });

  final StudentsAccess students;
  final GroupsAccess? groups;
  final String? studentId;

  @override
  State<StudentFormPage> createState() => _StudentFormPageState();
}

class _StudentFormPageState extends State<StudentFormPage> {
  StudentRow? _student;
  List<GroupEntry> _groups = const [];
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
    if (mounted) setState(() => _ready = true);
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.studentId != null;
    return Scaffold(
      appBar: AppBar(title: Text(editing ? 'تعديل طالب' : 'طالب جديد')),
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
  });

  final StudentsAccess students;
  final StudentRow? student;
  final List<GroupEntry> groups;

  @override
  State<_StudentForm> createState() => _StudentFormState();
}

class _StudentFormState extends State<_StudentForm> {
  late final _name = TextEditingController(text: widget.student?.name);
  late final _phone = TextEditingController(text: widget.student?.phone);
  late final _parentName = TextEditingController(
    text: widget.student?.parentName,
  );
  late final _parentPhone = TextEditingController(
    text: widget.student?.parentPhone,
  );
  late final _notes = TextEditingController(text: widget.student?.notes);
  late String? _groupId = widget.student?.groupId;
  late StudentStatus _status = widget.student?.status ?? StudentStatus.active;
  final _errors = <String, String>{};
  String? _formError;
  bool _saving = false;

  @override
  void dispose() {
    for (final c in [_name, _phone, _parentName, _parentPhone, _notes]) {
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
    if (_errors.isNotEmpty) {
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
        await widget.students.create(
          StudentDraft(
            name: name,
            phone: phone,
            parentName: parentName,
            parentPhone: parentPhone,
            groupId: _groupId,
            notes: notes,
          ),
        );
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
        };
        if (fields.isEmpty) {
          noChangesFeedback(context);
        } else {
          await widget.students.patch(s.id, fields);
          if (mounted) savedFeedback(context);
        }
      }
    } on Object {
      if (mounted) {
        setState(() => _formError = 'تعذّر الحفظ. راجع البيانات وحاول مرة أخرى.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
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
                      onSelected: (_) =>
                          setState(() => _groupId = g.group.id),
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
