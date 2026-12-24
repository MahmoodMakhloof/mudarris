import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../../l10n/gen/app_localizations.dart';
import '../auth_cubit.dart';

/// The layout every auth screen shares, like the website's first page: a green band with the logo, which draws itself,
/// and the title at headline size, then a sheet of paper with the form, scrollable and at most 420 wide.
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

  /// Links under the form (forgot password, create account, ...).
  final List<Widget> footer;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final (green, on) = c.solid(MdSection.home);
    Widget column(EdgeInsetsDirectional padding, List<Widget> children) =>
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: padding,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              ),
            ),
          ),
        );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
      ),
      child: Scaffold(
        backgroundColor: c.surface,
        body: Stack(
          children: [
            SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ColoredBox(
                    color: green,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SafeArea(
                          bottom: false,
                          child: column(
                            const EdgeInsetsDirectional.fromSTEB(
                              20,
                              28,
                              20,
                              24,
                            ),
                            [
                              const Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: MdLogo(
                                  height: 44,
                                  onDark: true,
                                  animate: true,
                                ),
                              ),
                              const SizedBox(height: MdSpace.s6),
                              Text(
                                title,
                                style: MdType.displayL.copyWith(
                                  color: on,
                                  height: 1.25,
                                ),
                              ),
                              if (subtitle != null)
                                Padding(
                                  padding: const EdgeInsetsDirectional.only(
                                    top: 4,
                                  ),
                                  child: Text(
                                    subtitle!,
                                    style: MdType.bodyL.copyWith(color: on),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        // The rounded top of the paper; the page below is the same paper.
                        Container(
                          height: MdRadius.sheet,
                          decoration: BoxDecoration(
                            color: c.surface,
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(MdRadius.sheet),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  SafeArea(
                    top: false,
                    child: column(
                      const EdgeInsetsDirectional.fromSTEB(20, 0, 20, 24),
                      [
                        ...children,
                        if (footer.isNotEmpty) ...[
                          const SizedBox(height: MdSpace.s3),
                          ...footer,
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            // The band stays behind the clock and the battery when the form scrolls under them.
            PositionedDirectional(
              top: 0,
              start: 0,
              end: 0,
              height: MediaQuery.paddingOf(context).top,
              child: ColoredBox(key: const Key('statusBarBand'), color: green),
            ),
          ],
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
        borderRadius: BorderRadius.circular(MdRadius.lg),
      ),
      child: Text(
        text,
        style: MdType.body.copyWith(color: isError ? c.warn : c.ok),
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
  AuthMailOff() => l10n.authResetByHand,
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
