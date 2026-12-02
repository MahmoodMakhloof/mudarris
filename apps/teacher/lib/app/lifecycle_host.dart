import 'package:flutter/widgets.dart';

import '../features/auth/auth_cubit.dart';
import 'sync_host.dart';

/// Feeds the app lifecycle to the PIN lock timer ([AuthCubit.appPaused] and
/// [AuthCubit.appResumed]) and to sync ([SyncAccess.onPaused] and
/// [SyncAccess.onResumed]: the 60 s fallback poll pauses in the background and a
/// resume pulls).
///
/// Only `paused` and `resumed` count: `inactive` is also what a system dialog or a
/// permission prompt looks like, and must not start the lock timer.
class LifecycleHost extends StatefulWidget {
  const LifecycleHost({
    super.key,
    required this.auth,
    required this.sync,
    required this.child,
  });

  final AuthCubit auth;
  final SyncAccess sync;
  final Widget child;

  @override
  State<LifecycleHost> createState() => _LifecycleHostState();
}

class _LifecycleHostState extends State<LifecycleHost>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
        widget.auth.appPaused();
        widget.sync.onPaused();
      case AppLifecycleState.resumed:
        // Lock first: `appResumed` decides synchronously-enough whether the app
        // locks; sync resumes either way (it only runs while AuthReady).
        widget.auth.appResumed();
        widget.sync.onResumed();
      case AppLifecycleState.inactive ||
          AppLifecycleState.hidden ||
          AppLifecycleState.detached:
        break;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
