import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../core/labels.dart';
import '../l10n/gen/app_localizations.dart';

/// Runs [init] (the dependency graph: secure storage, the encrypted database)
/// and shows [app] once it succeeds. When it throws (a corrupt or unreadable
/// key, a keystore error, a database from a newer build) the user gets a plain
/// Arabic recovery screen instead of a crash loop, with one confirmed action:
/// wipe the local data and scan the cards again («يرجى إعادة مسح الأكواد»).
class StartupGate extends StatefulWidget {
  const StartupGate({
    super.key,
    required this.init,
    required this.resetLocalData,
    required this.app,
  });

  /// Brings the app up. May throw; called again after a reset.
  final Future<void> Function() init;

  /// Wipes the local database and its key (the recovery action).
  final Future<void> Function() resetLocalData;

  /// The real app, built only after [init] succeeded.
  final Widget Function() app;

  @override
  State<StartupGate> createState() => _StartupGateState();
}

enum _Phase { starting, ready, failed }

class _StartupGateState extends State<StartupGate> {
  _Phase _phase = _Phase.starting;
  Widget? _app;
  bool _resetting = false;
  bool _resetFailed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    try {
      await widget.init();
      if (!mounted) return;
      setState(() {
        _app = widget.app();
        _phase = _Phase.ready;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _phase = _Phase.failed);
    }
  }

  Future<void> _reset() async {
    setState(() {
      _resetting = true;
      _resetFailed = false;
    });
    try {
      await widget.resetLocalData();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _resetting = false;
        _resetFailed = true;
      });
      return;
    }
    if (!mounted) return;
    setState(() => _phase = _Phase.starting);
    await _start();
    if (mounted) setState(() => _resetting = false);
  }

  @override
  Widget build(BuildContext context) => switch (_phase) {
    _Phase.ready => _app!,
    _Phase.starting => const SizedBox.shrink(),
    _Phase.failed => _RecoveryApp(
      resetting: _resetting,
      resetFailed: _resetFailed,
      onReset: _reset,
    ),
  };
}

/// The recovery screen in its own tiny app (the real router does not exist).
class _RecoveryApp extends StatelessWidget {
  const _RecoveryApp({
    required this.resetting,
    required this.resetFailed,
    required this.onReset,
  });
  final bool resetting;
  final bool resetFailed;
  final Future<void> Function() onReset;

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    locale: const Locale('ar'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    theme: MdTheme.light(),
    darkTheme: MdTheme.dark(),
    home: _RecoveryScreen(
      resetting: resetting,
      resetFailed: resetFailed,
      onReset: onReset,
    ),
  );
}

class _RecoveryScreen extends StatelessWidget {
  const _RecoveryScreen({
    required this.resetting,
    required this.resetFailed,
    required this.onReset,
  });
  final bool resetting;
  final bool resetFailed;
  final Future<void> Function() onReset;

  Future<void> _confirm(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text(startupResetConfirmTitle),
        content: const Text(startupResetConfirmBody),
        actions: [
          TextButton(
            key: const Key('startup-reset-cancel'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text(keyRemoveCancel),
          ),
          TextButton(
            key: const Key('startup-reset-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text(startupResetConfirm),
          ),
        ],
      ),
    );
    if (ok == true) await onReset();
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsetsDirectional.all(MdSpace.s6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.lock_reset, size: 48, color: c.primaryText),
                const SizedBox(height: MdSpace.s4),
                const Text(
                  startupFailedTitle,
                  textAlign: TextAlign.center,
                  style: MdType.titleM,
                ),
                const SizedBox(height: MdSpace.s2),
                Text(
                  startupFailedBody,
                  textAlign: TextAlign.center,
                  style: MdType.body.copyWith(color: c.textMuted),
                ),
                const SizedBox(height: MdSpace.s2),
                // The plan's recovery text: scan the cards again.
                Text(
                  rescanCodesNotice,
                  textAlign: TextAlign.center,
                  style: MdType.bodyStrong.copyWith(color: c.text),
                ),
                if (resetFailed) ...[
                  const SizedBox(height: MdSpace.s3),
                  Text(
                    startupResetFailed,
                    key: const Key('startup-reset-failed'),
                    textAlign: TextAlign.center,
                    style: MdType.body.copyWith(color: c.warn),
                  ),
                ],
                const SizedBox(height: MdSpace.s5),
                resetting
                    ? const CircularProgressIndicator()
                    : Builder(
                        builder: (context) => MdButton(
                          key: const Key('startup-reset'),
                          label: startupReset,
                          onPressed: () => _confirm(context),
                        ),
                      ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
