import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/features/staff/staff_form_page.dart';
import 'package:mudarris_teacher/features/subscription/upgrade_sheet.dart';
import 'package:mudarris_teacher/features/sync/sync_controls.dart';
import 'package:mudarris_teacher/features/sync/sync_status_page.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_staff.dart';
import '../../support/fake_sync.dart';
import '../../support/pump_app.dart';

const _limit = ApiException(
  status: 403,
  code: 'plan_limit_reached',
  message: 'x',
  details: {'resource': 'assistant', 'limit': 1, 'used': 1},
);

void main() {
  group('PlanLimitInfo', () {
    test('reads the REST refusal details', () {
      final i = PlanLimitInfo.fromException(_limit)!;
      expect(
        (i.suspended, i.resource, i.limit, i.used),
        (false, 'assistant', 1, 1),
      );
      expect(
        PlanLimitInfo.fromException(
          const ApiException(
            status: 403,
            code: 'subscription_suspended',
            message: 'x',
          ),
        )!.suspended,
        isTrue,
      );
      expect(
        PlanLimitInfo.fromException(
          const ApiException(status: 403, code: 'forbidden', message: 'x'),
        ),
        isNull,
      );
      expect(PlanLimitInfo.fromException(StateError('x')), isNull);
    });

    test('a rejected command code maps, anything else is null', () {
      expect(PlanLimitInfo.fromRejection('plan_limit_reached'), isNotNull);
      expect(
        PlanLimitInfo.fromRejection('subscription_suspended')!.suspended,
        isTrue,
      );
      expect(PlanLimitInfo.fromRejection('forbidden'), isNull);
      expect(PlanLimitInfo.fromRejection(null), isNull);
    });

    test('suspended copy says the data is safe', () {
      final body = const PlanLimitInfo(suspended: true).body(isOwner: true);
      expect(body, contains('بياناتك كلها محفوظة'));
    });
  });

  group('staff form', () {
    Future<void> save(
      WidgetTester tester,
      FakeStaffAccess staff,
      String role,
    ) async {
      tallScreen(tester);
      await tester.pumpWidget(
        wrapApp(FakeAuthCubit(readyAs(role)), StaffFormPage(staff: staff)),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('email')),
          matching: find.byType(TextField),
        ),
        'sara@example.com',
      );
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('name')),
          matching: find.byType(TextField),
        ),
        'سارة',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
    }

    testWidgets('plan_limit_reached opens the upgrade sheet for the owner', (
      tester,
    ) async {
      await save(tester, FakeStaffAccess()..createError = _limit, 'owner');
      expect(find.byKey(const Key('upgradeTitle')), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const Key('upgradeBody'))).data,
        contains('المساعدين'),
      );
      expect(find.byKey(const Key('upgradeAction')), findsOneWidget);
    });

    testWidgets(
      'subscription_suspended opens the sheet and says data is safe',
      (tester) async {
        await save(
          tester,
          FakeStaffAccess()
            ..createError = const ApiException(
              status: 403,
              code: 'subscription_suspended',
              message: 'x',
            ),
          'owner',
        );
        expect(
          tester.widget<Text>(find.byKey(const Key('upgradeBody'))).data,
          contains('بياناتك كلها محفوظة'),
        );
      },
    );

    testWidgets('another refusal does not open the sheet', (tester) async {
      await save(
        tester,
        FakeStaffAccess()
          ..createError = const ApiException(
            status: 409,
            code: 'email_taken',
            message: 'x',
          ),
        'owner',
      );
      expect(find.byKey(const Key('upgradeTitle')), findsNothing);
    });
  });

  group('sync status page', () {
    Future<FakeSyncControls> pump(WidgetTester tester, String role) async {
      final c = FakeSyncControls(
        SyncSnapshot(
          status: status(),
          log: [
            CommandLogEntry(
              commandId: 'c1',
              type: 'student.create',
              status: 'rejected',
              code: 'plan_limit_reached',
              details: const {'resource': 'student', 'limit': 120, 'used': 120},
              at: DateTime(2026, 12, 1),
            ),
          ],
        ),
      );
      await tester.pumpWidget(
        wrapApp(FakeAuthCubit(readyAs(role)), SyncStatusPage(controls: c)),
      );
      await tester.pumpAndSettle();
      return c;
    }

    testWidgets(
      'a student refused by the plan has its own message and opens the sheet, touching nothing',
      (tester) async {
        final c = await pump(tester, 'owner');
        expect(find.text('وصلت للحد الأقصى في باقتك'), findsOneWidget);
        await tester.tap(find.byKey(const Key('limit-c1')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('upgradeTitle')), findsOneWidget);
        await tester.tap(find.byKey(const Key('upgradeClose')));
        await tester.pumpAndSettle();
        expect(c.calls, isEmpty, reason: 'no acknowledge, retry or drop');
      },
    );

    testWidgets('a non-owner gets the explanation without an upgrade button', (
      tester,
    ) async {
      await pump(tester, 'assistant');
      await tester.tap(find.byKey(const Key('limit-c1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('upgradeAction')), findsNothing);
      expect(
        tester.widget<Text>(find.byKey(const Key('upgradeBody'))).data,
        contains('صاحب الحساب'),
      );
    });
  });
}
