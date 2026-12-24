import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart' show canonicalPhone;
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/env.dart';
import '../../l10n/gen/app_localizations.dart';
import '../money/receipt_share.dart' show LinkLauncher, launchExternal;
import 'auth_cubit.dart';
import 'widgets/auth_scaffold.dart';

/// `POST /auth/signup`: a new tenant with this user as its owner.
class SignupPage extends StatefulWidget {
  const SignupPage({super.key, this.onLogin, this.launch});

  final VoidCallback? onLogin;

  /// Opens the terms and privacy pages (injected in tests).
  final LinkLauncher? launch;

  @override
  State<SignupPage> createState() => _SignupPageState();
}

class _SignupPageState extends State<SignupPage> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _phone = TextEditingController();
  final Map<String, String?> _errors = {};
  String? _error;
  bool _busy = false;
  bool _acceptTerms = false;

  @override
  void dispose() {
    for (final c in [_name, _email, _password, _phone]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_acceptTerms) return;
    final l10n = AppLocalizations.of(context);
    String? required(TextEditingController c) =>
        c.text.trim().isEmpty ? l10n.authFieldRequired : null;
    setState(() {
      _errors
        ..['name'] = required(_name)
        ..['email'] = validateEmail(l10n, _email.text)
        ..['password'] = validateNewPassword(l10n, _password.text)
        ..['phone'] =
            _phone.text.trim().isEmpty || canonicalPhone(_phone.text) != null
            ? null
            : l10n.authInvalidPhone;
      _error = null;
    });
    if (_errors.values.any((e) => e != null)) return;
    setState(() => _busy = true);
    final f = await context.read<AuthCubit>().signup(
      email: _email.text,
      password: _password.text,
      displayName: _name.text,
      teacherName: _name.text,
      acceptTerms: _acceptTerms,
      phone: canonicalPhone(_phone.text),
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = f == null ? null : authFailureText(l10n, f);
    });
  }

  Uri _legal(String page) => Uri.parse('${Env.webBaseUrl}/$page');

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    const gap = SizedBox(height: MdSpace.s4);
    return AuthScaffold(
      title: l10n.authSignupTitle,
      subtitle: l10n.authSignupSubtitle,
      footer: [
        MdButton(
          label: l10n.authHaveAccount,
          kind: MdButtonKind.ghost,
          onPressed: widget.onLogin,
        ),
      ],
      children: [
        MdTextField(
          label: l10n.authDisplayName,
          // The server keeps a typed title out of the name and makes it the honorific
          // (SYNC_PROTOCOL.md, profile.patch): the placeholder only says what is expected.
          hint: l10n.authTeacherNameHint,
          controller: _name,
          error: _errors['name'],
          textInputAction: TextInputAction.next,
        ),
        gap,
        MdTextField(
          label: l10n.authEmail,
          controller: _email,
          error: _errors['email'],
          keyboardType: TextInputType.emailAddress,
          textDirection: TextDirection.ltr,
          textInputAction: TextInputAction.next,
        ),
        gap,
        PasswordField(
          label: l10n.authPassword,
          controller: _password,
          error: _errors['password'],
          textInputAction: TextInputAction.next,
        ),
        gap,
        MdTextField(
          key: const Key('signupPhone'),
          label: l10n.authPhone,
          controller: _phone,
          error: _errors['phone'],
          keyboardType: TextInputType.phone,
          textDirection: TextDirection.ltr,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: MdSpace.s1),
        Text(
          l10n.authPhoneWhy,
          style: MdType.bodyS.copyWith(color: MdColors.of(context).textMuted),
        ),
        gap,
        CheckboxListTile(
          key: const Key('acceptTerms'),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: _acceptTerms,
          onChanged: _busy
              ? null
              : (v) => setState(() => _acceptTerms = v ?? false),
          title: Text(l10n.authAcceptTerms),
        ),
        Wrap(
          spacing: MdSpace.s2,
          runSpacing: MdSpace.s2,
          children: [
            MdButton(
              key: const Key('termsLink'),
              label: l10n.authTermsLink,
              kind: MdButtonKind.ghost,
              dense: true,
              onPressed: () =>
                  (widget.launch ?? launchExternal)(_legal('terms')),
            ),
            MdButton(
              key: const Key('privacyLink'),
              label: l10n.authPrivacyLink,
              kind: MdButtonKind.ghost,
              dense: true,
              onPressed: () =>
                  (widget.launch ?? launchExternal)(_legal('privacy')),
            ),
          ],
        ),
        if (_error != null) ...[gap, AuthMessage(_error!)],
        const SizedBox(height: MdSpace.s5),
        MdButton(
          key: const Key('signupSubmit'),
          label: l10n.authSignupButton,
          loading: _busy,
          expand: true,
          onPressed: _acceptTerms ? _submit : null,
        ),
      ],
    );
  }
}
