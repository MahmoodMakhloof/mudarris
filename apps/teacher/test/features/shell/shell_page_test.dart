import 'package:flutter/widgets.dart' show Size;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_teacher/app/app.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/features/shell/recovery_notice.dart';
import 'package:mudarris_teacher/features/sync/sync_badge.dart';
import 'package:mudarris_teacher/features/sync/sync_controls.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_sync.dart';

void main() {
  late GoRouter router;

  Future<void> pump(
    WidgetTester tester,
    FakeAuthCubit auth, {
    FakeSyncAccess? sync,
    FakeRecoveryStore? recovery,
  }) async {
    router = buildRouter(auth: auth);
    await tester.pumpWidget(
      TeacherApp(
        router: router,
        auth: auth,
        sync: sync ?? FakeSyncAccess(),
        recovery: recovery,
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('the five tabs', (tester) async {
    await pump(tester, FakeAuthCubit(readyAs('owner')));
    for (final t in ['الرئيسية', 'الطلاب', 'المجموعات', 'الحسابات', 'المزيد']) {
      expect(find.text(t), findsWidgets);
    }
    expect(find.byType(MdBottomNav), findsOneWidget);
  });

  testWidgets('tabs navigate', (tester) async {
    await pump(tester, FakeAuthCubit(readyAs('owner')));
    await tester.tap(
      find.descendant(
        of: find.byType(MdBottomNav),
        matching: find.text('الطلاب'),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      router.routerDelegate.currentConfiguration.uri.toString(),
      '/students',
    );
  });

  group('المزيد', () {
    Future<void> openMore(WidgetTester tester, FakeAuthCubit auth) async {
      await pump(tester, auth);
      await tester.tap(
        find.descendant(
          of: find.byType(MdBottomNav),
          matching: find.text('المزيد'),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('a cashier does not see the exams entry', (tester) async {
      await openMore(
        tester,
        FakeAuthCubit(
          readyAs('cashier', ['view_students', 'collect_payments']),
        ),
      );
      expect(find.text('الامتحانات'), findsNothing);
      expect(find.text('حالة المزامنة'), findsOneWidget);
    });

    testWidgets('a user with view_exams sees it', (tester) async {
      await openMore(
        tester,
        FakeAuthCubit(readyAs('assistant', ['view_exams'])),
      );
      expect(find.text('الامتحانات'), findsOneWidget);
    });

    testWidgets('the owner sees every entry', (tester) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await openMore(tester, FakeAuthCubit(readyAs('owner')));
      for (final t in [
        'الامتحانات',
        'بنك الأسئلة',
        'التقارير',
        'المساعدين',
        'الإعدادات',
      ]) {
        expect(find.text(t), findsOneWidget, reason: t);
      }
    });
  });

  group('sync indicator', () {
    testWidgets('the app bar shows the badge and opens the status page', (
      tester,
    ) async {
      final controls = FakeSyncControls(
        SyncSnapshot(status: status(pending: 3)),
      );
      await pump(
        tester,
        FakeAuthCubit(readyAs('owner')),
        sync: FakeSyncAccess(controls),
      );
      expect(find.byType(SyncBadge), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      await tester.tap(find.byType(SyncBadge));
      await tester.pumpAndSettle();
      expect(find.text('مزامنة الآن'), findsOneWidget);
    });

    testWidgets('no controls yet: no badge, no crash', (tester) async {
      await pump(tester, FakeAuthCubit(readyAs('owner')));
      expect(find.byType(SyncBadge), findsNothing);
    });
  });

  group('recovery notice (P3-22)', () {
    testWidgets('shown once from the flag, with the lost count', (
      tester,
    ) async {
      final store = FakeRecoveryStore(
        RecoveryNotice(at: DateTime(2026, 12, 1), lost: 3),
      );
      await pump(tester, FakeAuthCubit(readyAs('owner')), recovery: store);
      expect(find.textContaining('لم نتمكن من استرجاعها'), findsOneWidget);
      expect(find.textContaining('عددها 3'), findsOneWidget);
      await tester.tap(find.text('حسنًا'));
      await tester.pumpAndSettle();
      expect(find.textContaining('لم نتمكن من استرجاعها'), findsNothing);
      expect(store.dismissed, 1);
    });

    testWidgets('an unreadable outbox says the count is unknown', (
      tester,
    ) async {
      final store = FakeRecoveryStore(
        RecoveryNotice(at: DateTime(2026, 12, 1), lost: null),
      );
      await pump(tester, FakeAuthCubit(readyAs('owner')), recovery: store);
      expect(find.textContaining('غير معروف'), findsOneWidget);
    });

    testWidgets('no flag, no notice', (tester) async {
      await pump(
        tester,
        FakeAuthCubit(readyAs('owner')),
        recovery: FakeRecoveryStore(null),
      );
      expect(find.textContaining('لم نتمكن من استرجاعها'), findsNothing);
    });
  });
}
