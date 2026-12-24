import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/contact.dart';
import '../../l10n/gen/app_localizations.dart';
import '../money/receipt_share.dart' show LinkLauncher;
import 'auth_cubit.dart';
import 'widgets/auth_scaffold.dart';

/// Posts `POST /auth/password-reset/request` and shows the same message whatever
/// the answer (the API never says whether the email exists). The reset itself
/// happens on the web. While the server sends no mail at all, nobody is told to
/// wait for one: the page leads to «كلّمنا».
class ForgotPasswordPage extends StatefulWidget {
  const ForgotPasswordPage({super.key, this.onBack, this.launch});

  final VoidCallback? onBack;

  /// Opens «كلّمنا» (injected in tests).
  final LinkLauncher? launch;

  @override
  State<ForgotPasswordPage> createState() => _ForgotPasswordPageState();
}

class _ForgotPasswordPageState extends State<ForgotPasswordPage> {
  final _email = TextEditingController();
  String? _emailError;
  String? _error;
  bool _sent = false;
  bool _byHand = false;
  bool _busy = false;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context);
    setState(() {
      _emailError = validateEmail(l10n, _email.text);
      _error = null;
    });
    if (_emailError != null) return;
    setState(() => _busy = true);
    final f = await context.read<AuthCubit>().requestReset(_email.text);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _sent = f == null;
      _byHand = f is AuthMailOff;
      _error = f == null || _byHand ? null : authFailureText(l10n, f);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AuthScaffold(
      title: l10n.authForgotTitle,
      subtitle: _sent || _byHand ? null : l10n.authForgotBody,
      footer: [
        MdButton(
          label: l10n.authBackToLogin,
          kind: MdButtonKind.ghost,
          onPressed: widget.onBack,
        ),
      ],
      children: _sent
          ? [AuthMessage(l10n.authResetSent, isError: false)]
          : _byHand
          ? [
              Text(
                l10n.authResetByHand,
                key: const Key('resetByHand'),
                style: MdType.body.copyWith(color: MdColors.of(context).text),
              ),
              const SizedBox(height: MdSpace.s5),
              MdButton(
                key: const Key('contactButton'),
                label: kContactLabel,
                expand: true,
                onPressed: () => openContact(widget.launch),
              ),
            ]
          : [
              MdTextField(
                label: l10n.authEmail,
                controller: _email,
                error: _emailError,
                keyboardType: TextInputType.emailAddress,
                textDirection: TextDirection.ltr,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
              ),
              if (_error != null) ...[
                const SizedBox(height: MdSpace.s4),
                AuthMessage(_error!),
              ],
              const SizedBox(height: MdSpace.s5),
              MdButton(
                label: l10n.authForgotSend,
                loading: _busy,
                expand: true,
                onPressed: _submit,
              ),
            ],
    );
  }
}
