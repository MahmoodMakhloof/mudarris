import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../core/count_label.dart';
import '../../data/repos/profile_repository.dart';
import '../../data/repos/students_repository.dart';
import '../money/money_support.dart';
import 'profile_validation.dart';
import 'settings_widgets.dart';

/// Reasons most teachers have, offered in one tap.
const kUsualReasons = ['يتيم', 'ظروف خاصة', 'متفوق', 'ابن زميل'];

/// What is wrong with a new reason called [label], in the teacher's words; null when it can be added to [reasons].
String? newReasonError(String label, List<ExemptionReason> reasons) =>
    validateExemptionLabel(label) ??
    (reasons.length >= kMaxExemptionReasons
        ? 'على الأكتر $kMaxExemptionReasons سبب'
        : reasons.any((r) => r.label == label.trim())
        ? 'السبب ده موجود قبل كده'
        : null);

/// [reasons] with a new one called [label] at the end. The key never changes once saved: it is what the students carry.
List<ExemptionReason> withReason(List<ExemptionReason> reasons, String label) {
  final name = label.trim();
  return [
    ...reasons,
    ExemptionReason(
      key: exemptionKeyFor(name, {for (final r in reasons) r.key}),
      label: name,
    ),
  ];
}

Future<void> saveReasons(ProfileAccess profile, List<ExemptionReason> l) =>
    profile.patch({
      'exemptionReasons': [for (final r in l) r.toJson()],
    });

/// Asks for a reason that is not in [reasons] yet and saves it, for a page that needs it now (a student's form). Gives back
/// the whole list, or null when nothing was added.
Future<List<ExemptionReason>?> askNewReason(
  BuildContext context, {
  required ProfileAccess profile,
  required List<ExemptionReason> reasons,
}) => showMoneyDialog(
  context,
  (_) => _NewReasonDialog(profile: profile, reasons: reasons),
);

/// Why a student pays nothing: the teacher's own list, picked from in the student's form and by a parent who asks for an
/// exemption when registering. Every change is saved as it is made. A reason some student has cannot be deleted: his form
/// would ask for another one.
class ExemptionReasonsPage extends StatelessWidget {
  const ExemptionReasonsPage({super.key, required this.profile, this.students});

  final ProfileAccess profile;
  final StudentsAccess? students;

  @override
  Widget build(BuildContext context) => SettingsScaffold(
    title: 'أسباب الإعفاء',
    section: MdSection.money,
    child: ProfileLoader(
      profile: profile,
      builder: (context, row) => _Form(
        profile: profile,
        students: students,
        first: row.billing.exemptionReasons,
      ),
    ),
  );
}

class _Form extends StatefulWidget {
  const _Form({
    required this.profile,
    required this.students,
    required this.first,
  });

  final ProfileAccess profile;
  final StudentsAccess? students;
  final List<ExemptionReason> first;

  @override
  State<_Form> createState() => _FormState();
}

class _FormState extends State<_Form> {
  final _input = TextEditingController();
  late List<ExemptionReason> _reasons = widget.first;
  StreamSubscription<List<StudentEntry>>? _sub;

  /// How many students have each reason, by key; null while it is not known.
  Map<String, int>? _used;
  String? _error;

  @override
  void initState() {
    super.initState();
    _sub = widget.students?.watch().listen((l) {
      final used = <String, int>{};
      for (final e in l) {
        final key = e.student.exemptionReason;
        if (key != null) used[key] = (used[key] ?? 0) + 1;
      }
      if (mounted) setState(() => _used = used);
    }, onError: (Object _) {});
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    _input.dispose();
    super.dispose();
  }

  Future<bool> _save(List<ExemptionReason> next) async {
    final before = _reasons;
    setState(() {
      _reasons = next;
      _error = null;
    });
    try {
      await saveReasons(widget.profile, next);
      return true;
    } on Object {
      if (mounted) {
        setState(() {
          _reasons = before;
          _error = 'متحفظش. جرّب تاني.';
        });
      }
      return false;
    }
  }

  Future<void> _add(String label) async {
    final err = newReasonError(label, _reasons);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    if (await _save(withReason(_reasons, label)) && mounted) _input.clear();
  }

  Future<void> _delete(ExemptionReason r) async {
    final before = _reasons;
    if (!await _save([..._reasons]..remove(r)) || !mounted) return;
    savedFeedback(
      context,
      pop: false,
      message: 'اتحذف «${r.label}»',
      action: SnackBarAction(label: 'رجّعه', onPressed: () => _save(before)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final muted = MdType.bodyS.copyWith(color: c.textMuted);
    final usual = [
      for (final u in kUsualReasons)
        if (!_reasons.any((r) => r.label == u)) u,
    ];
    return FormList(
      children: [
        Text(
          'بتختار منهم لما تعفي طالب من المصاريف، وبيظهروا في صفحة التسجيل لولي الأمر اللي عايز يطلب إعفاء.',
          style: muted,
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: MdSpace.s2,
          children: [
            Expanded(
              child: MdTextField(
                key: const Key('reasonInput'),
                label: 'سبب جديد',
                controller: _input,
                error: _error,
                maxLength: 100,
                onSubmitted: _add,
              ),
            ),
            Padding(
              padding: const EdgeInsetsDirectional.only(top: 26),
              child: MdButton(
                key: const Key('addReason'),
                label: 'ضيف',
                onPressed: () => _add(_input.text),
              ),
            ),
          ],
        ),
        if (usual.isNotEmpty)
          Wrap(
            spacing: MdSpace.s2,
            runSpacing: MdSpace.s2,
            children: [
              for (final u in usual)
                MdChip(
                  key: Key('usual:$u'),
                  label: '+ $u',
                  selected: false,
                  onTap: () => _add(u),
                ),
            ],
          ),
        if (_reasons.isEmpty)
          Text('لسه مفيش أسباب.', style: muted)
        else
          MdListGroup(
            children: [
              for (final r in _reasons)
                MdListRow(
                  key: Key('reason:${r.key}'),
                  title: r.label,
                  subtitle: switch (_used?[r.key]) {
                    final n? => 'مع ${studentsAr(n)}',
                    null => null,
                  },
                  trailing: (_used?.containsKey(r.key) ?? false)
                      ? null
                      : IconButton(
                          key: Key('deleteReason:${r.key}'),
                          tooltip: 'حذف «${r.label}»',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => _delete(r),
                        ),
                ),
            ],
          ),
      ],
    );
  }
}

class _NewReasonDialog extends StatefulWidget {
  const _NewReasonDialog({required this.profile, required this.reasons});

  final ProfileAccess profile;
  final List<ExemptionReason> reasons;

  @override
  State<_NewReasonDialog> createState() => _NewReasonDialogState();
}

class _NewReasonDialogState extends State<_NewReasonDialog> {
  final _input = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _add(String label) async {
    final err = newReasonError(label, widget.reasons);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    final next = withReason(widget.reasons, label);
    try {
      await saveReasons(widget.profile, next);
      if (mounted) Navigator.of(context).pop(next);
    } on Object {
      if (mounted) setState(() => _error = 'متحفظش. جرّب تاني.');
    }
  }

  @override
  Widget build(BuildContext context) => MoneyDialogShell(
    title: 'سبب إعفاء جديد',
    content: [
      MdTextField(
        key: const Key('reasonInput'),
        label: 'السبب',
        controller: _input,
        error: _error,
        maxLength: 100,
        autofocus: true,
        onSubmitted: _add,
      ),
      const SizedBox(height: MdSpace.s2),
      Wrap(
        spacing: MdSpace.s2,
        runSpacing: MdSpace.s2,
        children: [
          for (final u in kUsualReasons)
            if (!widget.reasons.any((r) => r.label == u))
              MdChip(
                key: Key('usual:$u'),
                label: '+ $u',
                selected: false,
                onTap: () => _add(u),
              ),
        ],
      ),
    ],
    actions: [
      MdButton(
        label: 'إلغاء',
        kind: MdButtonKind.ghost,
        onPressed: () => Navigator.of(context).pop(),
      ),
      MdButton(
        key: const Key('addReason'),
        label: 'ضيف',
        onPressed: () => _add(_input.text),
      ),
    ],
  );
}
