import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../../l10n/gen/app_localizations.dart';
import '../auth_cubit.dart';

/// The layout every auth screen shares (layout ported from the legacy tutoring app onto
/// `mudarris_design`): the shadda mark, a title and subtitle, then the form on a
/// card, centred and scrollable, at most 420 wide.
class AuthScaffold extends StatelessWidget {
  const AuthScaffold({
    super.key,
    required this.title,
    this.subtitle,
    required this.children,
    this.footer = const [],
  });

  final String title;
  final String? subtitle;
  final List<Widget> children;

  /// Links under the card (forgot password, create account, ...).
  final List<Widget> footer;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return Scaffold(
      backgroundColor: c.bg,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsetsDirectional.all(MdSpace.s5),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Center(child: MdShaddaMark(size: 56)),
                  const SizedBox(height: MdSpace.s4),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: MdType.displayL.copyWith(color: c.text),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: MdSpace.s2),
                    Text(
                      subtitle!,
                      textAlign: TextAlign.center,
                      style: MdType.body.copyWith(color: c.textMuted),
                    ),
                  ],
                  const SizedBox(height: MdSpace.s6),
                  MdCard(
                    padding: const EdgeInsetsDirectional.all(MdSpace.s5),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: children,
                    ),
                  ),
                  if (footer.isNotEmpty) ...[
                    const SizedBox(height: MdSpace.s4),
                    ...footer,
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A short message block inside an auth card (error or notice).
class AuthMessage extends StatelessWidget {
  const AuthMessage(this.text, {super.key, this.isError = true});

  final String text;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return Container(
      padding: const EdgeInsetsDirectional.all(MdSpace.s3),
      decoration: BoxDecoration(
        color: isError ? c.warnSoft : c.okSoft,
        borderRadius: BorderRadius.circular(MdRadius.sm),
      ),
      child: Text(
        text,
        style: MdType.bodyS.copyWith(color: isError ? c.warn : c.ok),
      ),
    );
  }
}

/// A password field with a show/hide toggle.
class PasswordField extends StatefulWidget {
  const PasswordField({
    super.key,
    required this.label,
    required this.controller,
    this.error,
    this.textInputAction,
    this.onSubmitted,
  });

  final String label;
  final TextEditingController controller;
  final String? error;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onSubmitted;

  @override
  State<PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<PasswordField> {
  bool _visible = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return MdTextField(
      label: widget.label,
      controller: widget.controller,
      error: widget.error,
      obscure: !_visible,
      textDirection: TextDirection.ltr,
      keyboardType: TextInputType.visiblePassword,
      textInputAction: widget.textInputAction,
      onSubmitted: widget.onSubmitted,
      suffix: IconButton(
        tooltip: _visible ? l10n.authHidePassword : l10n.authShowPassword,
        icon: Icon(_visible ? Icons.visibility_off : Icons.visibility),
        onPressed: () => setState(() => _visible = !_visible),
      ),
    );
  }
}

/// The Arabic text for [f]: `errorMessageAr(code)` for API failures (never the
/// server's English message).
String authFailureText(AppLocalizations l10n, AuthFailure f) => switch (f) {
  AuthApiFailure(:final code) => errorMessageAr(code),
  AuthNetworkFailure() => l10n.authNetworkError,
  AuthOtherUserPending(:final displayName) =>
    displayName.trim().isEmpty
        ? l10n.authOtherUserPendingUnknown
        : l10n.authOtherUserPending(displayName.trim()),
};

final _emailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

String? validateEmail(AppLocalizations l10n, String v) {
  final s = v.trim();
  if (s.isEmpty) return l10n.authFieldRequired;
  if (!_emailPattern.hasMatch(s)) return l10n.authInvalidEmail;
  return null;
}

String? validateNewPassword(AppLocalizations l10n, String v) {
  if (v.length < kMinPasswordLength || v.length > kMaxPasswordLength) {
    return l10n.authPasswordLength(
      '$kMinPasswordLength',
      '$kMaxPasswordLength',
    );
  }
  return null;
}
