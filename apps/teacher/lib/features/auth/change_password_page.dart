import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../l10n/gen/app_localizations.dart';
import 'auth_cubit.dart';
import 'widgets/auth_scaffold.dart';

/// Change-password: forced after a login with a temporary password
/// ([AuthMustChangePassword]), and reachable from settings. On success the cubit
/// re-registers the push token and moves to ready; [onDone] lets a settings route
/// pop itself.
class ChangePasswordPage extends StatefulWidget {
  const ChangePasswordPage({super.key, this.onDone});

  final VoidCallback? onDone;

  @override
  State<ChangePasswordPage> createState() => _ChangePasswordPageState();
}

class _ChangePasswordPageState extends State<ChangePasswordPage> {
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _confirm = TextEditingController();
  final Map<String, String?> _errors = {};
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_current, _next, _confirm]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context);
    setState(() {
      _errors
        ..['current'] = _current.text.isEmpty ? l10n.authFieldRequired : null
        ..['next'] = validateNewPassword(l10n, _next.text)
        ..['confirm'] = _confirm.text != _next.text
            ? l10n.authPasswordsDoNotMatch
            : null;
      _error = null;
    });
    if (_errors.values.any((e) => e != null)) return;
    setState(() => _busy = true);
    final f = await context.read<AuthCubit>().changePassword(
      current: _current.text,
      next: _next.text,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = f == null ? null : authFailureText(l10n, f);
    });
    if (f == null) widget.onDone?.call();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final forced = context.watch<AuthCubit>().state is AuthMustChangePassword;
    const gap = SizedBox(height: MdSpace.s4);
    return AuthScaffold(
      title: l10n.authChangePasswordTitle,
      subtitle: forced ? l10n.authMustChangeBody : null,
      children: [
        PasswordField(
          label: l10n.authCurrentPassword,
          controller: _current,
          error: _errors['current'],
          textInputAction: TextInputAction.next,
        ),
        gap,
        PasswordField(
          label: l10n.authNewPassword,
          controller: _next,
          error: _errors['next'],
          textInputAction: TextInputAction.next,
        ),
        gap,
        PasswordField(
          label: l10n.authConfirmPassword,
          controller: _confirm,
          error: _errors['confirm'],
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
        ),
        if (_error != null) ...[gap, AuthMessage(_error!)],
        const SizedBox(height: MdSpace.s5),
        MdButton(
          label: l10n.authChangePasswordButton,
          loading: _busy,
          expand: true,
          onPressed: _submit,
        ),
      ],
    );
  }
}
