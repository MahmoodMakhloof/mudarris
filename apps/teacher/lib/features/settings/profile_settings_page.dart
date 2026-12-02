import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../data/repos/profile_repository.dart';
import 'profile_validation.dart';
import 'settings_widgets.dart';

/// Name, honorific, contact phone, slogan, bio and whether registration is open.
/// Saves only what changed; choosing an honorific sends the gender with it.
class ProfileSettingsPage extends StatelessWidget {
  const ProfileSettingsPage({super.key, required this.profile});

  final ProfileAccess profile;

  @override
  Widget build(BuildContext context) => SettingsScaffold(
    title: 'بيانات الحساب',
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
  late final _phone = NormalizingController.phone(
    text: widget.row.contactPhone ?? '',
  );
  late final _slogan = TextEditingController(text: widget.row.slogan ?? '');
  late final _bio = TextEditingController(text: widget.row.bio ?? '');
  late Honorific _honorific = widget.row.honorific == Honorific.unknown
      ? (widget.row.gender == Gender.female ? Honorific.ustaza : Honorific.ustaz)
      : widget.row.honorific;
  late bool _open = widget.row.registrationOpen;
  String? _nameError;
  String? _phoneError;
  String? _sloganError;
  String? _bioError;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _slogan.dispose();
    _bio.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final r = widget.row;
    final nameErr = validateDisplayName(_name.text);
    final phoneErr = validateContactPhone(_phone.text);
    final sloganErr = validateSlogan(_slogan.text);
    final bioErr = validateBio(_bio.text);
    setState(() {
      _nameError = nameErr;
      _phoneError = phoneErr;
      _sloganError = sloganErr;
      _bioError = bioErr;
    });
    if (nameErr != null || phoneErr != null || sloganErr != null || bioErr != null) {
      return;
    }
    final fields = <String, dynamic>{};
    if (_name.text.trim() != r.displayName) {
      fields['displayName'] = _name.text.trim();
    }
    if (_honorific != r.honorific) {
      fields['honorific'] = _honorific.wire;
      fields['gender'] = genderOf(_honorific).wire;
    }
    final phone = _phone.text.trim().isEmpty ? null : canonicalPhone(_phone.text);
    if (phone != r.contactPhone) fields['contactPhone'] = phone;
    final slogan = _slogan.text.trim().isEmpty ? null : _slogan.text.trim();
    if (slogan != r.slogan) fields['slogan'] = slogan;
    final bio = _bio.text.trim().isEmpty ? null : _bio.text.trim();
    if (bio != r.bio) fields['bio'] = bio;
    if (_open != r.registrationOpen) fields['registrationOpen'] = _open;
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
        textInputAction: TextInputAction.next,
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
      MdTextField(
        key: const Key('contactPhone'),
        label: 'رقم التواصل',
        controller: _phone,
        error: _phoneError,
        keyboardType: _phone.keyboardType,
        textDirection: TextDirection.ltr,
      ),
      MdTextField(
        key: const Key('slogan'),
        label: 'الشعار',
        controller: _slogan,
        error: _sloganError,
        maxLength: 200,
      ),
      MdTextField(
        key: const Key('bio'),
        label: 'نبذة',
        controller: _bio,
        error: _bioError,
        maxLines: 4,
        maxLength: 2000,
      ),
      SwitchListTile(
        key: const Key('registrationOpen'),
        contentPadding: EdgeInsetsDirectional.zero,
        title: const Text('التسجيل مفتوح'),
        subtitle: const Text('يسمح لأولياء الأمور بطلب التسجيل من الصفحة العامة'),
        value: _open,
        onChanged: (v) => setState(() => _open = v),
      ),
      SaveButton(onPressed: _saving ? null : _save, loading: _saving),
    ],
  );
}
