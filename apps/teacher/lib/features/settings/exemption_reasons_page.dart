import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../data/repos/profile_repository.dart';
import 'profile_validation.dart';
import 'settings_widgets.dart';

/// The reasons a student may be exempted from fees. Keys are generated
/// (`reason_<n>` for an Arabic label) and never change once saved.
class ExemptionReasonsPage extends StatelessWidget {
  const ExemptionReasonsPage({super.key, required this.profile});

  final ProfileAccess profile;

  @override
  Widget build(BuildContext context) => SettingsScaffold(
    title: 'أسباب الإعفاء',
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
  final _input = TextEditingController();
  late List<ExemptionReason> _reasons = List.of(
    widget.row.billing.exemptionReasons,
  );
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _add() {
    final err =
        validateExemptionLabel(_input.text) ??
        (_reasons.length >= kMaxExemptionReasons
            ? 'الحد الأقصى $kMaxExemptionReasons سببًا'
            : null);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    final label = _input.text.trim();
    if (_reasons.any((r) => r.label == label)) {
      setState(() => _error = 'السبب مضاف بالفعل');
      return;
    }
    final key = exemptionKeyFor(label, {for (final r in _reasons) r.key});
    setState(() {
      _reasons = [..._reasons, ExemptionReason(key: key, label: label)];
      _input.clear();
      _error = null;
    });
  }

  Future<void> _save() async {
    final before = widget.row.billing.exemptionReasons;
    final same =
        before.length == _reasons.length &&
        [
          for (var i = 0; i < before.length; i++)
            before[i].key == _reasons[i].key &&
                before[i].label == _reasons[i].label,
        ].every((x) => x);
    if (same) {
      noChangesFeedback(context);
      return;
    }
    setState(() => _saving = true);
    try {
      await widget.profile.patch({
        'exemptionReasons': [for (final r in _reasons) r.toJson()],
      });
      if (mounted) savedFeedback(context);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return FormList(
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: MdTextField(
                key: const Key('reasonInput'),
                label: 'سبب جديد',
                controller: _input,
                error: _error,
                maxLength: 100,
                onSubmitted: (_) => _add(),
              ),
            ),
            const SizedBox(width: MdSpace.s2),
            Padding(
              padding: const EdgeInsetsDirectional.only(top: 26),
              child: IconButton(
                key: const Key('addReason'),
                tooltip: 'إضافة',
                icon: const Icon(Icons.add),
                onPressed: _add,
              ),
            ),
          ],
        ),
        if (_reasons.isEmpty)
          Text(
            'لا توجد أسباب بعد.',
            style: MdType.body.copyWith(color: c.textMuted),
          )
        else
          Column(
            children: [
              for (final r in _reasons)
                Padding(
                  padding: const EdgeInsetsDirectional.only(
                    bottom: MdSpace.s2,
                  ),
                  child: MdListRow(
                    title: r.label,
                    trailing: IconButton(
                      tooltip: 'حذف',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => setState(
                        () => _reasons = [..._reasons]..remove(r),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        SaveButton(onPressed: _saving ? null : _save, loading: _saving),
      ],
    );
  }
}
