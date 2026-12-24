import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../core/egypt_defaults.dart';
import '../../core/pick_sheets.dart';
import '../../data/repos/profile_repository.dart';
import 'profile_validation.dart';

const kManageSettings = 'manage_settings';

/// A settings screen: title bar plus [child], shown only to a holder of
/// `manage_settings` (fails closed; the router also redirects).
class SettingsScaffold extends StatelessWidget {
  const SettingsScaffold({
    super.key,
    required this.title,
    this.section = MdSection.info,
    required this.child,
  });

  final String title;
  final MdSection section;
  final Widget child;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: MdAppBar(title: title, section: section),
    body: PermissionGate(perm: kManageSettings, child: child),
  );
}

/// Waits for the first profile row from [profile] and builds [builder] with it.
/// The form below owns its state from then on: later feed rows do not overwrite
/// what the user is typing.
class ProfileLoader extends StatefulWidget {
  const ProfileLoader({
    super.key,
    required this.profile,
    required this.builder,
  });

  final ProfileAccess profile;
  final Widget Function(BuildContext context, TeacherProfileRow profile)
  builder;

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
  const FormList({super.key, required this.children, this.controller});

  final List<Widget> children;
  final ScrollController? controller;

  /// Not a [ListView]: it would drop what is far above, and [showFirstError] could not find it.
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    controller: controller,
    padding: const EdgeInsetsDirectional.all(MdSpace.s4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final c in children)
          Padding(
            padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s4),
            child: c,
          ),
      ],
    ),
  );
}

/// What is wrong with a choice, which has no box of its own to say it under.
class FieldError extends StatelessWidget {
  const FieldError(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.only(top: MdSpace.s1),
    child: Text(
      text,
      style: MdType.caption.copyWith(color: MdColors.of(context).warn),
    ),
  );
}

/// Brings the first thing that is wrong in the form at [form] into view. On a small phone it is often above what shows, and
/// then the save button seems to do nothing.
void showFirstError(BuildContext form) =>
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!form.mounted) return;
      Element? first;
      void look(Element e) {
        if (first != null) return;
        final w = e.widget;
        if (w is FieldError || (w is MdTextField && w.error != null)) {
          first = e;
        } else {
          e.visitChildElements(look);
        }
      }

      form.visitChildElements(look);
      final found = first;
      if (found == null) return;
      Scrollable.ensureVisible(
        found,
        alignment: 0.2,
        duration: mdDuration(form, MdMotion.base),
      );
    });

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: MdType.titleM.copyWith(color: MdColors.of(context).text),
  );
}

/// What a form rarely needs, folded under one line so the form stays short. The owner keeps [open], and opens it when a
/// field inside has an error.
class FormMore extends StatelessWidget {
  const FormMore({
    super.key,
    required this.open,
    required this.onToggle,
    required this.children,
    this.label = 'تفاصيل أكتر',
    this.note,
  });

  final bool open;
  final VoidCallback onToggle;
  final List<Widget> children;
  final String label;

  /// What is inside, in a few words.
  final String? note;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          expanded: open,
          child: InkWell(
            key: const Key('formMore'),
            borderRadius: BorderRadius.circular(MdRadius.lg),
            onTap: onToggle,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          style: MdType.titleM.copyWith(color: c.primaryText),
                        ),
                        if (note != null && !open)
                          Text(
                            note!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MdType.bodyS.copyWith(color: c.textMuted),
                          ),
                      ],
                    ),
                  ),
                  AnimatedRotation(
                    turns: open ? 0.5 : 0,
                    duration: mdDuration(context, MdMotion.base),
                    child: Icon(
                      Icons.expand_more_rounded,
                      color: c.primaryText,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (open)
          for (final w in children)
            Padding(
              padding: const EdgeInsetsDirectional.only(top: MdSpace.s3),
              child: w,
            ),
      ],
    );
  }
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

/// Says that it was saved, with the likely next step in [action], and leaves the screen when [pop] is set.
void savedFeedback(
  BuildContext context, {
  bool pop = true,
  String message = 'اتحفظ',
  SnackBarAction? action,
}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  messenger
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      action == null
          ? SnackBar(content: Text(message))
          : mdActionSnackBar(message: message, action: action),
    );
  if (pop) Navigator.of(context).maybePop();
}

void noChangesFeedback(BuildContext context) {
  ScaffoldMessenger.maybeOf(
    context,
  )?.showSnackBar(const SnackBar(content: Text('مفيش تغييرات')));
}

/// The four honorifics as chips. Choosing one also fixes the gender.
class HonorificPicker extends StatelessWidget {
  const HonorificPicker({
    super.key,
    required this.value,
    required this.onChanged,
  });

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

/// The grades as a small table, a row per stage: twelve long names become «ثانوي: أولى، تانية، تالتة». One or many can
/// be [selected].
class GradeCells extends StatelessWidget {
  const GradeCells({
    super.key,
    required this.selected,
    required this.onTap,
    this.section = MdSection.people,
  });

  final Set<String> selected;
  final ValueChanged<String> onTap;
  final MdSection section;

  static const _stages = {
    'secondary': 'ثانوي',
    'preparatory': 'إعدادي',
    'primary': 'ابتدائي',
  };

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    Widget cell(String key) => PickCell(
      key: Key('grade:$key'),
      label: EgyptDefaults.gradeSpoken(key).split(' ').first,
      semanticLabel: EgyptDefaults.gradeSpoken(key),
      section: section,
      selected: selected.contains(key),
      onTap: () => onTap(key),
    );
    return Column(
      children: [
        for (final MapEntry(key: stage, value: name) in _stages.entries) ...[
          if (stage != 'secondary') const SizedBox(height: MdSpace.s3),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 66,
                height: 48,
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    name,
                    style: MdType.bodyStrong.copyWith(color: c.text),
                  ),
                ),
              ),
              Expanded(
                child: _threes([
                  for (final k in EgyptDefaults.grades.keys)
                    if (EgyptDefaults.stageOf(k) == stage) cell(k),
                ]),
              ),
            ],
          ),
        ],
      ],
    );
  }

  static Widget _threes(List<Widget> cells) => Column(
    children: [
      for (var i = 0; i < cells.length; i += 3) ...[
        if (i > 0) const SizedBox(height: MdSpace.s2),
        Row(
          spacing: MdSpace.s2,
          children: [for (final w in cells.skip(i).take(3)) Expanded(child: w)],
        ),
      ],
    ],
  );
}

/// The subjects and grades a teacher teaches, by tapping: the usual subjects are there to pick, any other is typed (at
/// most 30).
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
  bool _typing = false;
  String? _error;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _emit() => widget.onChanged(List.of(_subjects), List.of(_grades));

  bool _add(String subject) {
    final err = validateSubject(subject, _subjects);
    setState(() {
      _error = err;
      if (err == null) _subjects = [..._subjects, subject.trim()];
    });
    if (err == null) _emit();
    return err == null;
  }

  void _remove(String subject) {
    setState(() {
      _error = null;
      _subjects = [..._subjects]..remove(subject);
    });
    _emit();
  }

  void _addTyped() {
    if (_add(_input.text)) {
      setState(() {
        _input.clear();
        _typing = false;
      });
    }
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
        Wrap(
          spacing: MdSpace.s2,
          // A chip has its own room above and below for the finger.
          children: [
            for (final s in {..._subjects, ...EgyptDefaults.subjects})
              FilterChip(
                key: Key('subject:$s'),
                label: Text(s),
                selected: _subjects.contains(s),
                onSelected: (on) => on ? _add(s) : _remove(s),
              ),
            if (!_typing)
              ActionChip(
                key: const Key('otherSubject'),
                avatar: const Icon(Icons.add_rounded, size: 18),
                label: const Text('مادة تانية'),
                onPressed: () => setState(() => _typing = true),
              ),
          ],
        ),
        if (_typing) ...[
          const SizedBox(height: MdSpace.s3),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: MdSpace.s2,
            children: [
              Expanded(
                child: MdTextField(
                  key: const Key('subjectInput'),
                  label: 'اسم المادة',
                  controller: _input,
                  autofocus: true,
                  onSubmitted: (_) => _addTyped(),
                  textInputAction: TextInputAction.done,
                ),
              ),
              Padding(
                padding: const EdgeInsetsDirectional.only(top: 27),
                child: MdButton(
                  key: const Key('addSubject'),
                  label: 'إضافة',
                  kind: MdButtonKind.secondary,
                  onPressed: _addTyped,
                ),
              ),
            ],
          ),
        ],
        if (error != null)
          Padding(
            padding: const EdgeInsetsDirectional.only(top: MdSpace.s2),
            child: Text(
              error,
              key: const Key('subjectsError'),
              style: MdType.bodyS.copyWith(color: c.warn),
            ),
          ),
        const SizedBox(height: MdSpace.s5),
        const SectionTitle('الصفوف'),
        const SizedBox(height: MdSpace.s3),
        GradeCells(
          selected: _grades.toSet(),
          onTap: (key) {
            setState(
              () => _grades = [
                for (final k in EgyptDefaults.grades.keys)
                  if (_grades.contains(k) != (k == key)) k,
              ],
            );
            _emit();
          },
        ),
      ],
    );
  }
}
