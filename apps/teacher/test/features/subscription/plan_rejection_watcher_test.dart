import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/data/sync/sync_engine.dart';
import 'package:mudarris_teacher/features/subscription/plan_rejection_watcher.dart';
import 'package:mudarris_teacher/features/sync/sync_controls.dart';

class _Controls implements SyncControls {
  final ctl = StreamController<SyncStatus>.broadcast();
  List<CommandLogEntry> log = [];

  @override
  Stream<SyncStatus> watch() => ctl.stream;
  @override
  Future<SyncSnapshot> snapshot() async => SyncSnapshot(
    status: const SyncStatus(
      pending: 0,
      sending: false,
      lastError: null,
      rejectedUnacknowledged: 1,
    ),
    log: log,
  );
  @override
  Future<void> retryQuarantined(String commandId) async {}
  @override
  Future<void> acknowledge(String commandId) async {}
  @override
  Future<void> syncNow() async {}
}

void main() {
  testWidgets(
    'a plan_limit rejection shows the sheet once; other rejections do not',
    (tester) async {
      final c = _Controls();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlanRejectionWatcher(controls: c, child: const Text('home')),
          ),
        ),
      );
      const s = SyncStatus(
        pending: 0,
        sending: false,
        lastError: null,
        rejectedUnacknowledged: 1,
      );

      c.log = [
        const CommandLogEntry(
          commandId: 'x',
          type: 'payment.record',
          status: 'rejected',
          code: 'not_found',
          at: null,
        ),
      ];
      c.ctl.add(s);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('upgradeTitle')), findsNothing);

      c.log = [
        const CommandLogEntry(
          commandId: 'a',
          type: 'student.create',
          status: 'rejected',
          code: 'plan_limit_reached',
          at: null,
          details: {'resource': 'student', 'limit': 120, 'used': 120},
        ),
      ];
      c.ctl.add(s);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('upgradeTitle')), findsOneWidget);

      await tester.tapAt(const Offset(5, 5)); // dismiss
      await tester.pumpAndSettle();
      c.ctl.add(s);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('upgradeTitle')),
        findsNothing,
        reason: 'the same command is not shown twice',
      );
    },
  );
}
