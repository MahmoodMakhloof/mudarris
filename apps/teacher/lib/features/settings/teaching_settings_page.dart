import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';

import '../../data/repos/profile_repository.dart';
import 'settings_widgets.dart';

/// Subjects (chips, at most 30) and the grades taught.
class TeachingSettingsPage extends StatelessWidget {
  const TeachingSettingsPage({super.key, required this.profile});

  final ProfileAccess profile;

  @override
  Widget build(BuildContext context) => SettingsScaffold(
    title: 'المواد والمراحل',
    child: ProfileLoader(
      profile: profile,
      builder: (context, row) => _Form(profile: profile, row: row),
    ),
  );
}

class _Form extends StatefulWidget {
  const _Form({required this.profile, required this.row});

  final ProfileAccess profile;
  final TeacherProfileRow row;

  @override
  State<_Form> createState() => _FormState();
}

class _FormState extends State<_Form> {
  late List<String> _subjects = List.of(widget.row.subjects);
  late List<String> _grades = List.of(widget.row.gradesTaught);
  bool _saving = false;
  String? _error;

  bool _same(List<String> a, List<String> b) =>
      a.length == b.length && [for (var i = 0; i < a.length; i++) a[i] == b[i]].every((x) => x);

  Future<void> _save() async {
    if (_subjects.isEmpty) {
      setState(() => _error = 'اختار مادة واحدة على الأقل');
      return;
    }
    setState(() => _error = null);
    final fields = <String, dynamic>{};
    if (!_same(_subjects, widget.row.subjects)) fields['subjects'] = _subjects;
    if (!_same(_grades, widget.row.gradesTaught)) {
      fields['gradesTaught'] = _grades;
    }
    if (fields.isEmpty) {
      noChangesFeedback(context);
      return;
    }
    setState(() => _saving = true);
    try {
      await widget.profile.patch(fields);
      if (mounted) savedFeedback(context);
    } on Object {
      if (mounted) {
        setState(() => _error = 'تعذّر الحفظ. راجع البيانات وحاول مرة أخرى.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => FormList(
    children: [
      SubjectsGradesEditor(
        subjects: _subjects,
        grades: _grades,
        subjectsError: _error,
        onChanged: (s, g) {
          _subjects = s;
          _grades = g;
          if (s.isNotEmpty && _error != null) setState(() => _error = null);
        },
      ),
      SaveButton(onPressed: _saving ? null : _save, loading: _saving),
    ],
  );
}
