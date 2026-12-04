import 'dart:async';

import 'package:flutter/material.dart';

import '../../data/sync/sync_engine.dart';
import '../sync/sync_controls.dart';
import 'upgrade_sheet.dart';

/// Shows [UpgradeSheet] once per rejected command when a flush reports `plan_limit_reached` or
/// `subscription_suspended` (a create queued offline or from a stale cache). The log entry stays on
/// the sync status page; this only makes the refusal visible where the teacher is.
class PlanRejectionWatcher extends StatefulWidget {
  const PlanRejectionWatcher({
    super.key,
    required this.controls,
    required this.child,
  });

  final SyncControls controls;
  final Widget child;

  @override
  State<PlanRejectionWatcher> createState() => _PlanRejectionWatcherState();
}

class _PlanRejectionWatcherState extends State<PlanRejectionWatcher> {
  StreamSubscription<SyncStatus>? _sub;
  final _shown = <String>{};
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _sub = widget.controls.watch().listen((s) {
      if (s.rejectedUnacknowledged > 0) unawaited(_check());
    }, onError: (Object _) {});
  }

  Future<void> _check() async {
    if (_busy) return;
    _busy = true;
    try {
      final snap = await widget.controls.snapshot();
      PlanLimitInfo? info;
      for (final e in snap.log) {
        if (_shown.contains(e.commandId)) continue;
        final i = PlanLimitInfo.fromRejection(e.code, e.details);
        if (i == null) continue;
        _shown.add(e.commandId);
        info ??= i;
      }
      if (info != null && mounted) await UpgradeSheet.show(context, info);
    } on Object {
      // The sync status page still lists the rejection.
    } finally {
      _busy = false;
    }
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
