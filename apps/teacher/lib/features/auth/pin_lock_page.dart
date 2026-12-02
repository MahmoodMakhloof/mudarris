import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../data/session/pin_lock.dart';
import '../../l10n/gen/app_localizations.dart';
import 'auth_cubit.dart';
import 'widgets/auth_scaffold.dart';

/// Shown in [AuthLocked]. Five wrong PINs end the session (password login), as
/// does "use my password".
class PinLockPage extends StatefulWidget {
  const PinLockPage({super.key});

  @override
  State<PinLockPage> createState() => _PinLockPageState();
}

class _PinLockPageState extends State<PinLockPage> {
  // Accepts Arabic-Indic and Persian digits, stores ASCII.
  final _pin = NormalizingController.digits();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context);
    if (_pin.text.isEmpty) {
      setState(() => _error = l10n.authFieldRequired);
      return;
    }
    setState(() => _busy = true);
    final PinResult r;
    try {
      r = await context.read<AuthCubit>().unlock(_pin.text);
    } catch (_) {
      // No longer locked (state moved on): nothing to report.
      if (mounted) setState(() => _busy = false);
      return;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _pin.clear();
      _error = switch (r) {
        PinWrong(:final remaining) => l10n.pinWrong('$remaining'),
        _ => null,
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AuthScaffold(
      title: l10n.pinLockTitle,
      subtitle: l10n.pinLockBody,
      footer: [
        MdButton(
          label: l10n.pinUsePassword,
          kind: MdButtonKind.ghost,
          onPressed: () => context.read<AuthCubit>().usePassword(),
        ),
      ],
      children: [
        MdTextField(
          label: l10n.pinLabel,
          controller: _pin,
          error: _error,
          obscure: true,
          maxLength: 6,
          keyboardType: _pin.keyboardType,
          textDirection: TextDirection.ltr,
          // ASCII, Arabic-Indic and Persian digits; the controller normalises.
          inputFormatters: [
            FilteringTextInputFormatter.allow(
              RegExp('[0-9\u0660-\u0669\u06F0-\u06F9]'),
            ),
          ],
          textInputAction: TextInputAction.done,
          autofocus: true,
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: MdSpace.s5),
        MdButton(
          label: l10n.pinUnlock,
          loading: _busy,
          expand: true,
          onPressed: _submit,
        ),
      ],
    );
  }
}
