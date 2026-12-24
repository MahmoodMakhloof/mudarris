import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../data/repos/profile_repository.dart';
import 'profile_validation.dart';
import 'settings_widgets.dart';

/// His name and title, as every message, receipt and card says them. Saves only what changed; choosing an honorific sends
/// the gender with it.
class ProfileSettingsPage extends StatelessWidget {
  const ProfileSettingsPage({super.key, required this.profile});

  final ProfileAccess profile;

  @override
  Widget build(BuildContext context) => SettingsScaffold(
    title: 'اسمك ولقبك',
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
  late final _name = TextEditingController(text: widget.row.displayName);
  late Honorific _honorific = widget.row.honorific == Honorific.unknown
      ? (widget.row.gender == Gender.female ? Honorific.ustaza : Honorific.ustaz)
      : widget.row.honorific;
  String? _nameError;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final r = widget.row;
    final nameErr = validateDisplayName(_name.text);
    setState(() => _nameError = nameErr);
    if (nameErr != null) return;
    final fields = <String, dynamic>{};
    if (_name.text.trim() != r.displayName) {
      fields['displayName'] = _name.text.trim();
    }
    if (_honorific != r.honorific) {
      fields['honorific'] = _honorific.wire;
      fields['gender'] = genderOf(_honorific).wire;
    }
    if (fields.isEmpty) {
      noChangesFeedback(context);
      return;
    }
    setState(() => _saving = true);
    try {
      await widget.profile.patch(fields);
      if (mounted) savedFeedback(context);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => FormList(
    children: [
      MdTextField(
        key: const Key('displayName'),
        label: 'الاسم',
        controller: _name,
        error: _nameError,
        textInputAction: TextInputAction.done,
      ),
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionTitle('اللقب'),
          const SizedBox(height: MdSpace.s2),
          HonorificPicker(
            value: _honorific,
            onChanged: (h) => setState(() => _honorific = h),
          ),
        ],
      ),
      Text(
        'كده بيتكتب في الرسايل والإيصالات وعلى البطاقات وفي تطبيق العائلة.',
        style: MdType.bodyS.copyWith(color: MdColors.of(context).textMuted),
      ),
      SaveButton(onPressed: _saving ? null : _save, loading: _saving),
    ],
  );
}
