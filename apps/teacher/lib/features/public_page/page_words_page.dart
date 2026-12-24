import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../data/repos/profile_repository.dart';
import '../settings/profile_validation.dart';
import '../settings/settings_widgets.dart';

/// What his page says: the line under his name, a few words about him, and the number its WhatsApp and call buttons use.
/// Saves only what changed.
class PageWordsPage extends StatelessWidget {
  const PageWordsPage({super.key, required this.profile});

  final ProfileAccess profile;

  @override
  Widget build(BuildContext context) => SettingsScaffold(
    title: 'الكلام ورقم التواصل',
    section: MdSection.message,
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
  late final _slogan = TextEditingController(text: widget.row.slogan);
  late final _bio = TextEditingController(text: widget.row.bio);
  late final _phone = NormalizingController.phone(
    text: widget.row.contactPhone ?? '',
  );
  String? _sloganError;
  String? _bioError;
  String? _phoneError;
  bool _saving = false;

  @override
  void dispose() {
    for (final c in [_slogan, _bio, _phone]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _sloganError = validateSlogan(_slogan.text);
      _bioError = validateBio(_bio.text);
      _phoneError = validateContactPhone(_phone.text);
    });
    if ([_sloganError, _bioError, _phoneError].nonNulls.isNotEmpty) {
      showFirstError(context);
      return;
    }
    String? words(TextEditingController c) =>
        c.text.trim().isEmpty ? null : c.text.trim();
    final r = widget.row;
    final slogan = words(_slogan), bio = words(_bio);
    final phone = words(_phone) == null ? null : canonicalPhone(_phone.text);
    final fields = <String, dynamic>{
      if (slogan != r.slogan) 'slogan': slogan,
      if (bio != r.bio) 'bio': bio,
      if (phone != r.contactPhone) 'contactPhone': phone,
    };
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
  Widget build(BuildContext context) {
    final muted = MdType.bodyS.copyWith(color: MdColors.of(context).textMuted);
    return FormList(
      children: [
        MdTextField(
          key: const Key('slogan'),
          label: 'جملة تحت اسمك',
          hint: 'مثلًا: الفيزياء تتفهم، ماتتحفظش',
          controller: _slogan,
          error: _sloganError,
          maxLength: 200,
        ),
        MdTextField(
          key: const Key('bio'),
          label: 'نبذة عنك',
          hint: 'بتدرّس من امتى، وطريقتك في الشرح، ونتايج طلابك.',
          controller: _bio,
          error: _bioError,
          maxLines: 5,
          maxLength: 2000,
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MdTextField(
              key: const Key('contactPhone'),
              label: 'رقم التواصل',
              controller: _phone,
              error: _phoneError,
              keyboardType: _phone.keyboardType,
              textDirection: TextDirection.ltr,
            ),
            const SizedBox(height: MdSpace.s2),
            Text(
              'بيظهر لأي حد يفتح صفحتك: زرار واتساب وزرار اتصال. سيبه فاضي لو مش عايز تعرضه.',
              style: muted,
            ),
          ],
        ),
        SaveButton(onPressed: _saving ? null : _save, loading: _saving),
      ],
    );
  }
}
