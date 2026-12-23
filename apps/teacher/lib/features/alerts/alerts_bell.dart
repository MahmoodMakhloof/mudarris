import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../data/repos/alerts_repository.dart';

/// The app-bar bell: the server's `unseen` count as a badge. Alerts are online
/// only, so a failed read keeps the last count and shows nothing new (no error
/// in the app bar). The count is read on start, after the alerts page closes and
/// when [refreshOn] fires (at most once per [kBellRefreshGap]).
class AlertsBell extends StatefulWidget {
  const AlertsBell({
    super.key,
    required this.alerts,
    required this.onOpen,
    this.refreshOn,
    this.now,
  });

  final AlertsAccess alerts;

  /// Opens the alerts page; completes when it closes.
  final Future<void> Function() onOpen;
  final Stream<void>? refreshOn;
  final DateTime Function()? now;

  @override
  State<AlertsBell> createState() => _AlertsBellState();
}

const kBellRefreshGap = Duration(seconds: 30);

class _AlertsBellState extends State<AlertsBell> {
  int _unseen = 0;
  DateTime? _lastRead;
  StreamSubscription<void>? _sub;

  DateTime _now() => (widget.now ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _read();
    _sub = widget.refreshOn?.listen((_) {
      final last = _lastRead;
      if (last == null || _now().difference(last) >= kBellRefreshGap) _read();
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _read() async {
    _lastRead = _now();
    try {
      final page = await widget.alerts.list();
      if (mounted) setState(() => _unseen = page.unseen);
    } on Object {
      // Offline or a server error: the bell stays as it was.
    }
  }

  Future<void> _open() async {
    await widget.onOpen();
    if (mounted) await _read();
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return Semantics(
      button: true,
      label: _unseen > 0 ? 'التنبيهات، $_unseen جديد' : 'التنبيهات',
      child: InkResponse(
        key: const Key('alertsBell'),
        onTap: _open,
        radius: 24,
        child: Padding(
          padding: const EdgeInsetsDirectional.symmetric(
            horizontal: MdSpace.s3,
            vertical: MdSpace.s2,
          ),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Icon(Icons.notifications_outlined, size: 26, color: c.textMuted),
              if (_unseen > 0)
                PositionedDirectional(
                  top: -4,
                  end: -6,
                  child: DecoratedBox(
                    key: const Key('alertsBadge'),
                    decoration: BoxDecoration(
                      color: c.warnFill,
                      borderRadius: BorderRadius.circular(MdRadius.pill),
                    ),
                    child: Padding(
                      padding: const EdgeInsetsDirectional.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      child: Text(
                        _unseen > 99 ? '99+' : '$_unseen',
                        style: MdType.label.copyWith(color: c.onWarnFill),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
