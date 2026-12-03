import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../core/egypt_defaults.dart';
import '../../data/repos/profile_repository.dart';
import 'profile_validation.dart';

const kManageSettings = 'manage_settings';

/// A settings screen: title bar plus [child], shown only to a holder of
/// `manage_settings` (fails closed; the router also redirects).
class SettingsScaffold extends StatelessWidget {
  const SettingsScaffold({super.key, required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: PermissionGate(perm: kManageSettings, child: child),
  );
}

/// Waits for the first profile row from [profile] and builds [builder] with it.
/// The form below owns its state from then on: later feed rows do not overwrite
/// what the user is typing.
class ProfileLoader extends StatefulWidget {
  const ProfileLoader({super.key, required this.profile, required this.builder});

  final ProfileAccess profile;
  final Widget Function(BuildContext context, TeacherProfileRow profile) builder;

  @override
  State<ProfileLoader> createState() => _ProfileLoaderState();
}

class _ProfileLoaderState extends State<ProfileLoader> {
  TeacherProfileRow? _row;
  StreamSubscription<TeacherProfileRow?>? _sub;

  @override
  void initState() {
    super.initState();
    _sub = widget.profile.watch().listen((p) {
      if (p != null && _row == null && mounted) setState(() => _row = p);
    }, onError: (Object _) {});
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final row = _row;
    if (row == null) return const Center(child: CircularProgressIndicator());
    return widget.builder(context, row);
  }
}

/// A scrolling form column with the standard page padding.
class FormList extends StatelessWidget {
  const FormList({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsetsDirectional.all(MdSpace.s4),
    children: [
      for (final c in children)
        Padding(
          padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s4),
          child: c,
        ),
    ],
  );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: MdType.titleM.copyWith(color: MdColors.of(context).text),
  );
}

class SaveButton extends StatelessWidget {
  const SaveButton({
    super.key,
    required this.onPressed,
    this.label = 'حفظ',
    this.loading = false,
  });

  final VoidCallback? onPressed;
  final String label;
  final bool loading;

  @override
  Widget build(BuildContext context) => MdButton(
    key: const Key('save'),
    label: label,
    onPressed: onPressed,
    loading: loading,
    expand: true,
  );
}

/// Shows [message] and, when [pop] is set, leaves the screen.
void savedFeedback(BuildContext context, {bool pop = true}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  messenger?.showSnackBar(const SnackBar(content: Text('تم الحفظ')));
  if (pop) Navigator.of(context).maybePop();
}

void noChangesFeedback(BuildContext context) {
  ScaffoldMessenger.maybeOf(
    context,
  )?.showSnackBar(const SnackBar(content: Text('لا توجد تغييرات')));
}

/// The four honorifics as chips. Choosing one also fixes the gender.
class HonorificPicker extends StatelessWidget {
  const HonorificPicker({super.key, required this.value, required this.onChanged});

  final Honorific value;
  final ValueChanged<Honorific> onChanged;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: MdSpace.s2,
    runSpacing: MdSpace.s2,
    children: [
      for (final h in kHonorifics)
        ChoiceChip(
          label: Text(honorificLabel(h)),
          selected: h == value,
          onSelected: (_) => onChanged(h),
        ),
    ],
  );
}

/// Subject chips (add and remove, at most 30) and the grades taught.
class SubjectsGradesEditor extends StatefulWidget {
  const SubjectsGradesEditor({
    super.key,
    required this.subjects,
    required this.grades,
    required this.onChanged,
    this.subjectsError,
  });

  final List<String> subjects;
  final List<String> grades;
  final void Function(List<String> subjects, List<String> grades) onChanged;

  /// An error the host wants shown under the subjects (for example none added).
  final String? subjectsError;

  @override
  State<SubjectsGradesEditor> createState() => _SubjectsGradesEditorState();
}

class _SubjectsGradesEditorState extends State<SubjectsGradesEditor> {
  final _input = TextEditingController();
  late List<String> _subjects = List.of(widget.subjects);
  late List<String> _grades = List.of(widget.grades);
  String? _error;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _emit() => widget.onChanged(List.of(_subjects), List.of(_grades));

  void _add() {
    final err = validateSubject(_input.text, _subjects);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    setState(() {
      _subjects = [..._subjects, _input.text.trim()];
      _input.clear();
      _error = null;
    });
    _emit();
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final error = _error ?? widget.subjectsError;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('المواد'),
        const SizedBox(height: MdSpace.s2),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: MdTextField(
                key: const Key('subjectInput'),
                label: 'اسم المادة',
                controller: _input,
                error: error,
                onSubmitted: (_) => _add(),
                textInputAction: TextInputAction.done,
              ),
            ),
            const SizedBox(width: MdSpace.s2),
            Padding(
              padding: const EdgeInsetsDirectional.only(top: 26),
              child: IconButton(
                key: const Key('addSubject'),
                tooltip: 'إضافة',
                icon: const Icon(Icons.add),
                onPressed: _add,
              ),
            ),
          ],
        ),
        const SizedBox(height: MdSpace.s2),
        Wrap(
          spacing: MdSpace.s2,
          runSpacing: MdSpace.s2,
          children: [
            for (final s in _subjects)
              InputChip(
                label: Text(s),
                onDeleted: () {
                  setState(() => _subjects = [..._subjects]..remove(s));
                  _emit();
                },
              ),
          ],
        ),
        Text(
          '${_subjects.length} من $kMaxSubjects',
          style: MdType.caption.copyWith(color: c.textMuted),
        ),
        const SizedBox(height: MdSpace.s4),
        const SectionTitle('المراحل والصفوف'),
        const SizedBox(height: MdSpace.s2),
        Wrap(
          spacing: MdSpace.s2,
          runSpacing: MdSpace.s2,
          children: [
            for (final e in EgyptDefaults.grades.entries)
              FilterChip(
                label: Text(e.value),
                selected: _grades.contains(e.key),
                onSelected: (on) {
                  setState(() {
                    _grades = on
                        ? [
                            for (final k in EgyptDefaults.grades.keys)
                              if (_grades.contains(k) || k == e.key) k,
                          ]
                        : ([..._grades]..remove(e.key));
                  });
                  _emit();
                },
              ),
          ],
        ),
      ],
    );
  }
}
