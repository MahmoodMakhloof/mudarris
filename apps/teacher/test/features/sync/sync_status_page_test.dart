import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/data/sync/command_specs.dart';
import 'package:mudarris_teacher/data/sync/sync_engine.dart';
import 'package:mudarris_teacher/features/sync/sync_badge.dart';
import 'package:mudarris_teacher/features/sync/sync_controls.dart';
import 'package:mudarris_teacher/features/sync/sync_status_page.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_sync.dart';
import '../../support/pump_app.dart';

final _t0 = DateTime(2026, 12, 1, 9);

QueuedCommand q(String id, String type, {DateTime? at}) =>
    QueuedCommand(commandId: id, type: type, createdAt: at ?? _t0);

CommandLogEntry rejected(String id, String type, String? code) =>
    CommandLogEntry(
      commandId: id,
      type: type,
      status: 'rejected',
      code: code,
      at: _t0,
    );

void main() {
  setUpAll(() {
    kCommandSpecs['payment.record'] = CommandSpec(
      type: 'payment.record',
      labelAr: 'تسجيل دفعة',
      applyLocal: (tx, p, id) async {},
    );
    kCommandSpecs['student.patch'] = CommandSpec(
      type: 'student.patch',
      labelAr: 'تعديل بيانات طالب',
      applyLocal: (tx, p, id) async {},
    );
  });
  tearDownAll(kCommandSpecs.clear);

  Future<FakeSyncControls> pumpPage(
    WidgetTester tester,
    SyncSnapshot snap,
  ) async {
    final c = FakeSyncControls(snap);
    await tester.pumpWidget(
      wrapApp(FakeAuthCubit(readyAs('owner')), SyncStatusPage(controls: c)),
    );
    await tester.pumpAndSettle();
    return c;
  }

  group('rejection messages', () {
    testWidgets('a rejected payment.record with forbidden', (tester) async {
      await pumpPage(
        tester,
        SyncSnapshot(
          status: status(),
          log: [rejected('c1', 'payment.record', 'forbidden')],
        ),
      );
      expect(find.text('تسجيل دفعة'), findsOneWidget);
      expect(find.text('معندكش صلاحية للعملية دي'), findsOneWidget);
    });

    testWidgets('an unknown code falls back with the code in it', (
      tester,
    ) async {
      await pumpPage(
        tester,
        SyncSnapshot(
          status: status(),
          log: [rejected('c1', 'student.patch', 'zzz')],
        ),
      );
      expect(find.text('العملية متمتش (zzz)'), findsOneWidget);
    });

    test('the fixed table', () {
      const table = {
        'forbidden': 'معندكش صلاحية للعملية دي',
        'not_found': 'مش موجود أو اتحذف',
        'entity_deleted': 'ده اتحذف',
        'validation_failed': 'البيانات مش مظبوطة',
        'already_exists': 'موجود قبل كده',
        'invalid_transition': 'الحالة مبتتغيّرش كده',
        'invoice_has_payments': 'الفاتورة اللي عليها مدفوعات مبتتلغيش',
        'insufficient_credit': 'المدفوع مقدم مش كفاية',
        'exceeds_remaining': 'المبلغ أكبر من المتبقي',
        'net_would_be_negative': 'الصافي هيبقى بالسالب',
        'adjustment_not_open': 'التعديل ده اتقرر فيه قبل كده',
        'conflict_not_open': 'التعارض ده اتحل قبل كده',
        'not_billable': 'الشهر ده مفيش حاجة تتحاسب',
      };
      for (final e in table.entries) {
        expect(rejectionMessageAr(e.key), e.value, reason: e.key);
      }
      expect(rejectionMessageAr(null), 'العملية متمتش');
    });

    testWidgets('acknowledge removes the entry', (tester) async {
      final c = await pumpPage(
        tester,
        SyncSnapshot(
          status: status(),
          log: [rejected('c1', 'student.patch', 'forbidden')],
        ),
      );
      await tester.tap(find.text('تم'));
      await tester.pumpAndSettle();
      expect(c.calls, ['ack:c1']);
      expect(find.text('معندكش صلاحية للعملية دي'), findsNothing);
    });

    testWidgets(
      'A-I3: a refused payment shows student, month and amount, and "تم" asks first',
      (tester) async {
        final c = await pumpPage(
          tester,
          SyncSnapshot(
            status: status(),
            log: [
              CommandLogEntry(
                commandId: 'p1',
                type: 'payment.record',
                status: 'rejected',
                code: 'validation_failed',
                at: _t0,
                detail: 'منى أحمد - ديسمبر 2026 - 250 ج.م',
              ),
            ],
          ),
        );
        expect(find.byKey(const Key('detail-p1')), findsOneWidget);
        expect(
          find.text('منى أحمد - ديسمبر 2026 - 250 ج.م'),
          findsOneWidget,
        );

        await tester.tap(find.text('تم'));
        await tester.pumpAndSettle();
        expect(c.calls, isEmpty, reason: 'not dismissed before confirming');
        expect(
          find.textContaining('منى أحمد - ديسمبر 2026 - 250 ج.م'),
          findsNWidgets(2),
          reason: 'the dialog repeats the details',
        );
        await tester.tap(find.byKey(const Key('keepRejected')));
        await tester.pumpAndSettle();
        expect(c.calls, isEmpty);
        expect(find.byKey(const Key('detail-p1')), findsOneWidget);

        await tester.tap(find.text('تم'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('dismissRejected')));
        await tester.pumpAndSettle();
        expect(c.calls, ['ack:p1']);
      },
    );

    testWidgets('an expired command says so', (tester) async {
      await pumpPage(
        tester,
        SyncSnapshot(
          status: status(),
          log: [
            CommandLogEntry(
              commandId: 'c9',
              type: 'student.patch',
              status: 'expired',
              code: 'expired',
              at: _t0,
            ),
          ],
        ),
      );
      expect(find.text('العملية دي وقتها فات قبل ما تتبعت'), findsOneWidget);
    });
  });

  group('status notices', () {
    testWidgets('pending commands are listed by Arabic label, with a count', (
      tester,
    ) async {
      await pumpPage(
        tester,
        SyncSnapshot(
          status: status(pending: 2),
          pending: [q('a', 'student.patch'), q('b', 'payment.record')],
        ),
      );
      expect(find.text('تعديل بيانات طالب'), findsOneWidget);
      expect(find.text('تسجيل دفعة'), findsOneWidget);
      expect(find.textContaining('مستنية تتبعت: 2'), findsOneWidget);
    });

    testWidgets('a very old queued payment is flagged', (tester) async {
      await pumpPage(
        tester,
        SyncSnapshot(
          status: status(pending: 1),
          pending: [
            q(
              'a',
              'payment.record',
              at: DateTime.now().subtract(const Duration(days: 100)),
            ),
          ],
        ),
      );
      expect(find.text('قديمة'), findsOneWidget);
    });

    testWidgets('pullError is shown in Arabic, never raw', (tester) async {
      await pumpPage(
        tester,
        SyncSnapshot(status: status(pullError: 'SocketException: boom')),
      );
      expect(
        find.text('مقدرناش نحدّث البيانات من السيرفر. هنجرّب تاني لوحدنا.'),
        findsOneWidget,
      );
      expect(find.textContaining('SocketException'), findsNothing);
    });

    testWidgets('updateRequired shows the update banner', (tester) async {
      await pumpPage(
        tester,
        SyncSnapshot(status: status(updateRequired: true)),
      );
      expect(
        find.text('لازم تحدّث التطبيق عشان المزامنة تكمّل. نزّل آخر نسخة من mudarris.online.'),
        findsOneWidget,
      );
    });

    testWidgets('blockedPermanent shows the notice with the code', (
      tester,
    ) async {
      await pumpPage(
        tester,
        SyncSnapshot(status: status(blockedPermanent: true, blockedCode: 403)),
      );
      expect(find.textContaining('رمز 403'), findsOneWidget);
      expect(find.byKey(const Key('syncContact')), findsOneWidget);
    });

    testWidgets('stuck photos are counted', (tester) async {
      await pumpPage(tester, SyncSnapshot(status: status(stuckPhotos: 3)));
      expect(
        find.textContaining('عمليات مستنية رفع الصور: 3'),
        findsOneWidget,
      );
    });

    testWidgets('quiet when everything is fine', (tester) async {
      await pumpPage(tester, SyncSnapshot(status: status()));
      expect(find.text('كل حاجة اتبعتت ومتحدّثة'), findsOneWidget);
    });

    testWidgets('sync now calls the controls', (tester) async {
      final c = await pumpPage(tester, SyncSnapshot(status: status()));
      await tester.tap(find.text('زامن دلوقتي'));
      await tester.pumpAndSettle();
      expect(c.calls, ['syncNow']);
    });

    testWidgets('shows the last pull time', (tester) async {
      await pumpPage(
        tester,
        SyncSnapshot(
          status: status(),
          lastPullAt: DateTime.now().subtract(const Duration(minutes: 5)),
        ),
      );
      expect(find.textContaining('آخر تحديث: من 5 دقايق'), findsOneWidget);
    });
  });

  group('quarantine', () {
    testWidgets('payment.record is first and highlighted', (tester) async {
      await pumpPage(
        tester,
        SyncSnapshot(
          // The snapshot is already ordered by the controls; the page must keep
          // that order, not re-sort alphabetically.
          status: status(
            quarantinedByType: {'payment.record': 1, 'student.patch': 2},
          ),
          quarantined: [
            q('p1', 'payment.record'),
            q('s1', 'student.patch'),
            q('s2', 'student.patch'),
          ],
        ),
      );
      final pay = tester.getTopLeft(find.byKey(const Key('quarantine-p1')));
      final s1 = tester.getTopLeft(find.byKey(const Key('quarantine-s1')));
      final s2 = tester.getTopLeft(find.byKey(const Key('quarantine-s2')));
      expect(pay.dy, lessThan(s1.dy));
      expect(s1.dy, lessThan(s2.dy));
      expect(find.byKey(const Key('quarantine-highlight-p1')), findsOneWidget);
      expect(find.byKey(const Key('quarantine-highlight-s1')), findsNothing);
      expect(find.text('جرّب تاني'), findsNWidgets(3));
    });

    testWidgets('the page orders a payment first even if handed it last', (
      tester,
    ) async {
      await pumpPage(
        tester,
        SyncSnapshot(
          status: status(),
          quarantined: [q('s1', 'student.patch'), q('p1', 'payment.record')],
        ),
      );
      expect(
        tester.getTopLeft(find.byKey(const Key('quarantine-p1'))).dy,
        lessThan(tester.getTopLeft(find.byKey(const Key('quarantine-s1'))).dy),
      );
    });

    testWidgets('a raw last error is never shown; a known code is translated', (
      tester,
    ) async {
      await pumpPage(
        tester,
        SyncSnapshot(
          status: status(),
          quarantined: [
            QueuedCommand(
              commandId: 'a',
              type: 'student.patch',
              createdAt: _t0,
              lastError: 'SocketException: boom',
            ),
            QueuedCommand(
              commandId: 'b',
              type: 'student.patch',
              createdAt: _t0,
              lastError: 'forbidden',
            ),
          ],
        ),
      );
      expect(find.textContaining('SocketException'), findsNothing);
      expect(
        find.text('العملية دي ماتبعتتش. جرّب تاني.'),
        findsOneWidget,
      );
      expect(find.text('معندكش صلاحية للعملية دي'), findsOneWidget);
    });

    testWidgets('a snapshot that throws (closed DB) does not crash the page', (
      tester,
    ) async {
      final c = FakeSyncControls(SyncSnapshot(status: status()))
        ..failSnapshot = true;
      await tester.pumpWidget(
        wrapApp(FakeAuthCubit(readyAs('owner')), SyncStatusPage(controls: c)),
      );
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('retry releases the command and leaves quarantine', (
      tester,
    ) async {
      final c = await pumpPage(
        tester,
        SyncSnapshot(
          status: status(),
          quarantined: [q('p1', 'payment.record')],
        ),
      );
      await tester.tap(find.text('جرّب تاني'));
      await tester.pumpAndSettle();
      expect(c.calls, ['retry:p1']);
      expect(find.byKey(const Key('quarantine-p1')), findsNothing);
    });
  });

  group('SyncBadge', () {
    Future<void> pumpBadge(WidgetTester tester, SyncStatus s) async {
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs('owner')),
          SyncBadge(status: Stream.value(s)),
        ),
      );
      await tester.pump();
    }

    testWidgets('green dot while sending', (tester) async {
      await pumpBadge(tester, status(sending: true));
      expect(find.byKey(const Key('sync-dot-sending')), findsOneWidget);
      expect(find.byKey(const Key('sync-dot-brick')), findsNothing);
    });

    testWidgets('brick dot for unacknowledged rejections', (tester) async {
      await pumpBadge(tester, status(rejectedUnacknowledged: 1));
      expect(find.byKey(const Key('sync-dot-brick')), findsOneWidget);
    });

    testWidgets('a quarantined payment also asks for attention', (
      tester,
    ) async {
      await pumpBadge(tester, status(quarantinedByType: {'payment.record': 1}));
      expect(find.byKey(const Key('sync-dot-brick')), findsOneWidget);
    });

    testWidgets('the pending count is a number', (tester) async {
      await pumpBadge(tester, status(pending: 7));
      expect(find.text('7'), findsOneWidget);
    });

    testWidgets('nothing to say: no dot, no number', (tester) async {
      await pumpBadge(tester, status());
      expect(find.byKey(const Key('sync-dot-sending')), findsNothing);
      expect(find.byKey(const Key('sync-dot-brick')), findsNothing);
      expect(find.text('0'), findsNothing);
    });
  });
}
