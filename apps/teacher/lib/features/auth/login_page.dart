import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../l10n/gen/app_localizations.dart';
import 'auth_cubit.dart';
import 'widgets/auth_scaffold.dart';

/// Email and password login. Navigation follows [AuthCubit]'s state (Task 15
/// router); this page only reports failures.
class LoginPage extends StatefulWidget {
  const LoginPage({super.key, this.onForgotPassword, this.onSignup});

  final VoidCallback? onForgotPassword;
  final VoidCallback? onSignup;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  String? _emailError;
  String? _passwordError;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context);
    setState(() {
      _emailError = validateEmail(l10n, _email.text);
      _passwordError = _password.text.isEmpty ? l10n.authFieldRequired : null;
      _error = null;
    });
    if (_emailError != null || _passwordError != null) return;
    setState(() => _busy = true);
    final f = await context.read<AuthCubit>().login(
      _email.text,
      _password.text,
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
    final state = context.watch<AuthCubit>().state;
    final notice = switch (state) {
      AuthExpired(reason: AuthExpired.pinLockedOut) => l10n.authPinLockedOut,
      AuthExpired() => l10n.authSessionExpired,
      _ => null,
    };
    return AuthScaffold(
      title: l10n.authLoginTitle,
      subtitle: l10n.authLoginSubtitle,
      footer: [
        MdButton(
          label: l10n.authForgotPassword,
          kind: MdButtonKind.ghost,
          onPressed: widget.onForgotPassword,
        ),
        const SizedBox(height: MdSpace.s2),
        MdButton(
          label: l10n.authCreateAccount,
          kind: MdButtonKind.ghost,
          onPressed: widget.onSignup,
        ),
      ],
      children: [
        if (notice != null && _error == null) ...[
          AuthMessage(notice),
          const SizedBox(height: MdSpace.s4),
        ],
        MdTextField(
          label: l10n.authEmail,
          controller: _email,
          error: _emailError,
          keyboardType: TextInputType.emailAddress,
          textDirection: TextDirection.ltr,
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: MdSpace.s4),
        PasswordField(
          label: l10n.authPassword,
          controller: _password,
          error: _passwordError,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
        ),
        if (_error != null) ...[
          const SizedBox(height: MdSpace.s4),
          AuthMessage(_error!),
        ],
        const SizedBox(height: MdSpace.s5),
        MdButton(
          label: l10n.authLoginButton,
          loading: _busy,
          expand: true,
          onPressed: _submit,
        ),
      ],
    );
  }
}
