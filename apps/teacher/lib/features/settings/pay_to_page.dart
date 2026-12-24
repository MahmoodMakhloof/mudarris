import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../data/repos/profile_repository.dart';
import '../money/pay_to.dart';
import 'settings_widgets.dart';

const kPayToRoute = '/more/settings/pay-to';

/// المزيد > الإعدادات > أرقام التحويل: where parents transfer the fees. They read it beside what they owe, and it goes into the
/// payment reminder. The owner's alone, here and on the server: whoever changes it changes whose pocket the fees go to.
class PayToPage extends StatelessWidget {
  const PayToPage({super.key, required this.profile});

  final ProfileAccess profile;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const MdAppBar(title: 'أرقام التحويل', section: MdSection.money),
    body: PermissionGate(
      perm: kOwnerOnly,
      child: ProfileLoader(
        profile: profile,
        builder: (context, row) => _Form(profile: profile, row: row),
      ),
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
  late final _wallet = TextEditingController(text: widget.row.payWallet ?? '');
  late final _instapay = TextEditingController(
    text: widget.row.payInstapay ?? '',
  );

  /// What the profile holds now: this page may be saved more than once.
  late String? _hadWallet = widget.row.payWallet;
  late String? _hadInstapay = widget.row.payInstapay;
  bool _checked = false;
  bool _saving = false;

  @override
  void dispose() {
    _wallet.dispose();
    _instapay.dispose();
    super.dispose();
  }

  static bool _empty(TextEditingController c) => c.text.trim().isEmpty;

  String? get _walletError => _empty(_wallet) || isValidPhoneInput(_wallet.text)
      ? null
      : 'اكتب رقم موبايل مصري، 11 رقم.';

  String? get _instapayError =>
      _empty(_instapay) || canonicalInstapay(_instapay.text) != null
      ? null
      : 'اكتب عنوانك زي ahmed@instapay، أو رقم موبايل، أو رابط من التطبيق.';

  Future<void> _save() async {
    setState(() => _checked = true);
    if (_walletError != null || _instapayError != null) return;
    final wallet = canonicalPhone(_wallet.text);
    final instapay = canonicalInstapay(_instapay.text);
    final fields = {
      if (wallet != _hadWallet) 'payWallet': wallet,
      if (instapay != _hadInstapay) 'payInstapay': instapay,
    };
    if (fields.isEmpty) return noChangesFeedback(context);
    setState(() => _saving = true);
    try {
      await widget.profile.patch(fields);
      _hadWallet = wallet;
      _hadInstapay = instapay;
      if (!mounted) return;
      // As it was kept: «ahmed» is an address now.
      _wallet.text = wallet ?? '';
      _instapay.text = instapay ?? '';
      savedFeedback(context);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final muted = MdType.bodyS.copyWith(color: c.textMuted);
    final words = payToAr(
      wallet: canonicalPhone(_wallet.text),
      instapay: canonicalInstapay(_instapay.text),
    );
    Widget field(Widget f, String help) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        f,
        const SizedBox(height: MdSpace.s1),
        Text(help, style: muted),
      ],
    );
    return FormList(
      children: [
        Text(
          'أولياء الأمور بيشوفوها جنب المبلغ المطلوب، وبتتكتب في تذكير المصروفات. الفلوس بتوصلك إنت على طول، وبعدها سجّل الدفعة هنا زي أي دفعة.',
          style: MdType.body.copyWith(color: c.text),
        ),
        field(
          MdTextField(
            key: const Key('payWallet'),
            label: 'رقم المحفظة',
            hint: '01012345678',
            controller: _wallet,
            keyboardType: TextInputType.phone,
            textDirection: TextDirection.ltr,
            textInputAction: TextInputAction.next,
            error: _checked ? _walletError : null,
            onChanged: (_) => setState(() {}),
          ),
          'فودافون كاش، أو أي محفظة على رقم موبايل',
        ),
        field(
          MdTextField(
            key: const Key('payInstapay'),
            label: 'إنستاباي',
            hint: 'ahmed@instapay',
            controller: _instapay,
            keyboardType: TextInputType.emailAddress,
            textDirection: TextDirection.ltr,
            textInputAction: TextInputAction.done,
            error: _checked ? _instapayError : null,
            onChanged: (_) => setState(() {}),
          ),
          'عنوانك، أو رقم الموبايل، أو رابط الدفع بتاعك',
        ),
        if (words.isNotEmpty)
          MdCard(
            key: const Key('payToPreview'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('في التذكير', style: muted),
                Text(
                  'للتحويل: $words',
                  style: MdType.body.copyWith(color: c.text),
                ),
              ],
            ),
          ),
        SaveButton(onPressed: _saving ? null : _save, loading: _saving),
      ],
    );
  }
}
