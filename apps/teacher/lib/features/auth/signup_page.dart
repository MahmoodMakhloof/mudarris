import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../l10n/gen/app_localizations.dart';
import 'auth_cubit.dart';
import 'widgets/auth_scaffold.dart';

/// `POST /auth/signup`: a new tenant with this user as its owner.
class SignupPage extends StatefulWidget {
  const SignupPage({super.key, this.onLogin});

  final VoidCallback? onLogin;

  @override
  State<SignupPage> createState() => _SignupPageState();
}

class _SignupPageState extends State<SignupPage> {
  final _name = TextEditingController();
  final _teacher = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final Map<String, String?> _errors = {};
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_name, _teacher, _email, _password]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context);
    String? required(TextEditingController c) =>
        c.text.trim().isEmpty ? l10n.authFieldRequired : null;
    setState(() {
      _errors
        ..['name'] = required(_name)
        ..['teacher'] = required(_teacher)
        ..['email'] = validateEmail(l10n, _email.text)
        ..['password'] = validateNewPassword(l10n, _password.text);
      _error = null;
    });
    if (_errors.values.any((e) => e != null)) return;
    setState(() => _busy = true);
    final f = await context.read<AuthCubit>().signup(
      email: _email.text,
      password: _password.text,
      displayName: _name.text,
      teacherName: _teacher.text,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = f == null ? null : authFailureText(l10n, f);
    });
  }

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
          controller: _name,
          error: _errors['name'],
          textInputAction: TextInputAction.next,
        ),
        gap,
        MdTextField(
          label: l10n.authTeacherName,
          controller: _teacher,
          error: _errors['teacher'],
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
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
        ),
        if (_error != null) ...[gap, AuthMessage(_error!)],
        const SizedBox(height: MdSpace.s5),
        MdButton(
          label: l10n.authSignupButton,
          loading: _busy,
          expand: true,
          onPressed: _submit,
        ),
      ],
    );
  }
}
