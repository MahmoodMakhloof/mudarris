import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/app/app.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/data/repos/alerts_repository.dart';
import 'package:mudarris_teacher/features/alerts/alerts_bell.dart';
import 'package:mudarris_teacher/features/alerts/alerts_page.dart';
import 'package:mudarris_teacher/features/registrations/registrations_routes.dart';
import 'package:mudarris_teacher/features/subscription/subscription_routes.dart';

import '../../support/fake_alerts.dart';
import '../../support/fake_auth_cubit.dart';
import '../../support/fake_registrations.dart';
import '../../support/fake_sync.dart';
import '../../support/pump_app.dart';

const _a1 = '00000000-0000-4000-8000-0000000000a1';
const _a2 = '00000000-0000-4000-8000-0000000000a2';
const _a3 = '00000000-0000-4000-8000-0000000000a3';

class _Tokens implements TokenProvider {
  @override
  Future<String?> accessToken() async => 'token';

  @override
  Future<String?> refreshAfter401() async => null;
}

void main() {
  group('AlertsRepository (online REST)', () {
    test('list passes before; seen sends upTo', () async {
      final calls = <http.Request>[];
      final client = MockClient((r) async {
        calls.add(r);
        if (r.url.path.endsWith('/alerts/seen')) {
          return http.Response('', 204);
        }
        return http.Response(
          jsonEncode({'items': <Object>[], 'unseen': 4, 'next': null}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final repo = AlertsRepository(
        AlertsApi(
          ApiClient(
            baseUrl: Uri.parse('https://x.test'),
            http: client,
            tokens: _Tokens(),
          ),
        ),
      );
      final page = await repo.list(before: _a2);
      expect(page.unseen, 4);
      expect(calls.last.url.queryParameters['before'], _a2);
      await repo.seen(_a1);
      expect(calls.last.method, 'POST');
      expect(jsonDecode(calls.last.body), {'upTo': _a1});
    });
  });

  group('StaffAlertsPage', () {
    late FakeAlertsAccess alerts;
    final opened = <String>[];

    Future<void> pump(
      WidgetTester tester,
      FakeAlertsAccess a, {
      String role = 'owner',
      List<String> perms = const [],
    }) async {
      tallScreen(tester);
      alerts = a;
      opened.clear();
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs(role, perms)),
          StaffAlertsPage(alerts: a, onOpenRoute: opened.add),
        ),
      );
      await tester.pumpAndSettle();
    }

    FakeAlertsAccess two({int unseen = 2}) => FakeAlertsAccess(
      pages: [
        [
          alertItem(_a2, title: 'الأحدث', seen: unseen == 0),
          alertItem(_a1, title: 'الأقدم', seen: true),
        ],
      ],
      unseen: unseen,
    );

    testWidgets('lists the alerts, newest first, unseen ones marked', (
      tester,
    ) async {
      await pump(tester, two());
      expect(find.text('الأحدث'), findsOneWidget);
      expect(find.text('الأقدم'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('الأحدث')).dy,
        lessThan(tester.getTopLeft(find.text('الأقدم')).dy),
      );
      expect(find.byKey(const Key('unseen:$_a2')), findsOneWidget);
      expect(find.byKey(const Key('unseen:$_a1')), findsNothing);
    });

    testWidgets('on open it marks seen up to the newest item', (tester) async {
      await pump(tester, two());
      expect(alerts.seenCalls, [_a2]);
    });

    testWidgets('nothing unseen: nothing is marked', (tester) async {
      await pump(tester, two(unseen: 0));
      expect(alerts.seenCalls, isEmpty);
    });

    testWidgets('a failed seen mark keeps the list', (tester) async {
      final a = two()..seenError = NetworkException('down');
      await pump(tester, a);
      expect(find.text('الأحدث'), findsOneWidget);
      expect(find.byKey(const Key('alertsOffline')), findsNothing);
    });

    testWidgets('offline: a clear Arabic state with retry, then it loads', (
      tester,
    ) async {
      final a = two()..listError = NetworkException('no route');
      await pump(tester, a);
      expect(find.byKey(const Key('alertsOffline')), findsOneWidget);
      expect(find.textContaining('الإنترنت'), findsWidgets);
      expect(find.text('الأحدث'), findsNothing);
      a.listError = null;
      await tester.tap(find.byKey(const Key('alertsRetry')));
      await tester.pumpAndSettle();
      expect(find.text('الأحدث'), findsOneWidget);
      expect(find.byKey(const Key('alertsOffline')), findsNothing);
      expect(a.seenCalls, [_a2]);
    });

    testWidgets('a server error is an error state, not the offline one', (
      tester,
    ) async {
      final a = two()
        ..listError = const ApiException(
          status: 500,
          code: 'internal',
          message: 'boom',
        );
      await pump(tester, a);
      expect(find.byKey(const Key('alertsError')), findsOneWidget);
      expect(find.byKey(const Key('alertsOffline')), findsNothing);
      expect(find.textContaining('boom'), findsNothing);
    });

    testWidgets('an empty list says so and marks nothing', (tester) async {
      await pump(tester, FakeAlertsAccess(pages: [const []]));
      expect(find.byKey(const Key('noAlerts')), findsOneWidget);
      expect(alerts.seenCalls, isEmpty);
    });

    testWidgets('more pages load with before=next and are not marked again', (
      tester,
    ) async {
      final a = FakeAlertsAccess(
        pages: [
          [alertItem(_a3, title: 'ثالث')],
          [alertItem(_a2, title: 'تاني')],
        ],
        unseen: 2,
      );
      await pump(tester, a);
      expect(find.text('تاني'), findsNothing);
      await tester.tap(find.byKey(const Key('alertsMore')));
      await tester.pumpAndSettle();
      expect(a.listCalls, [null, _a3]);
      expect(find.text('تاني'), findsOneWidget);
      expect(find.text('ثالث'), findsOneWidget);
      expect(find.byKey(const Key('alertsMore')), findsNothing);
      expect(a.seenCalls, [_a3]);
    });

    testWidgets(
      'a registration alert opens the inbox for view_students; others do nothing',
      (tester) async {
        final a = FakeAlertsAccess(
          pages: [
            [
              alertItem(_a2),
              alertItem(_a1, kind: 'something_new', title: 'جديد'),
            ],
          ],
          unseen: 2,
        );
        await pump(tester, a);
        await tester.tap(find.text('طلب تسجيل جديد'));
        await tester.pumpAndSettle();
        expect(opened, [kRegistrationsRoute]);
        await tester.tap(find.text('جديد'));
        await tester.pumpAndSettle();
        expect(opened, [kRegistrationsRoute]);
      },
    );

    testWidgets('one about the plan opens the subscription', (tester) async {
      for (final kind in ['plan_limit', 'billing', 'billing_notice']) {
        opened.clear();
        await pump(
          tester,
          FakeAlertsAccess(
            pages: [
              [alertItem(_a1, kind: kind, title: 'اشتراكك هيتجدد قريب')],
            ],
            unseen: 1,
          ),
        );
        await tester.tap(find.text('اشتراكك هيتجدد قريب'));
        await tester.pumpAndSettle();
        expect(opened, [kSubscriptionRoute], reason: kind);
      }
    });

    testWidgets('without view_students the registration alert does not link', (
      tester,
    ) async {
      await pump(tester, two(), role: 'staff', perms: ['view_groups']);
      await tester.tap(find.text('الأحدث'));
      await tester.pumpAndSettle();
      expect(opened, isEmpty);
    });
  });

  group('AlertsBell', () {
    Future<void> pump(
      WidgetTester tester,
      FakeAlertsAccess a, {
      Future<void> Function()? onOpen,
      DateTime Function()? now,
      Stream<void>? refreshOn,
    }) async {
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs('owner')),
          AlertsBell(
            key: UniqueKey(),
            alerts: a,
            onOpen: onOpen ?? () async {},
            refreshOn: refreshOn,
            now: now,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('the badge shows unseen (Western digits), none when zero', (
      tester,
    ) async {
      await pump(tester, FakeAlertsAccess(pages: [const []], unseen: 3));
      expect(find.byKey(const Key('alertsBadge')), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      await pump(tester, FakeAlertsAccess(pages: [const []], unseen: 0));
      expect(find.byKey(const Key('alertsBadge')), findsNothing);
    });

    testWidgets('a big count is capped', (tester) async {
      await pump(tester, FakeAlertsAccess(pages: [const []], unseen: 140));
      expect(find.text('99+'), findsOneWidget);
    });

    testWidgets('offline: the bell stays quiet (no badge, no crash)', (
      tester,
    ) async {
      final a = FakeAlertsAccess()..listError = NetworkException('x');
      await pump(tester, a);
      expect(find.byKey(const Key('alertsBell')), findsOneWidget);
      expect(find.byKey(const Key('alertsBadge')), findsNothing);
    });

    testWidgets('after the alerts page closes, the count is read again', (
      tester,
    ) async {
      final a = FakeAlertsAccess(pages: [const []], unseen: 3);
      await pump(
        tester,
        a,
        onOpen: () async {
          a.unseen = 0; // the page marked everything seen
        },
      );
      await tester.tap(find.byKey(const Key('alertsBell')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('alertsBadge')), findsNothing);
    });

    testWidgets('a refresh trigger re-reads at most once per 30 seconds', (
      tester,
    ) async {
      final a = FakeAlertsAccess(pages: [const []], unseen: 1);
      var t = DateTime.utc(2026, 12, 2, 10);
      final trigger = StreamController<void>.broadcast();
      addTearDown(trigger.close);
      await pump(tester, a, now: () => t, refreshOn: trigger.stream);
      expect(a.listCalls, hasLength(1));
      trigger.add(null);
      await tester.pumpAndSettle();
      expect(a.listCalls, hasLength(1), reason: 'throttled');
      t = t.add(const Duration(seconds: 31));
      a.unseen = 5;
      trigger.add(null);
      await tester.pumpAndSettle();
      expect(a.listCalls, hasLength(2));
      expect(find.text('5'), findsOneWidget);
    });
  });

  group('under the real router shell', () {
    late FakeAuthCubit auth;
    late GoRouter router;
    late FakeAlertsAccess alerts;

    Future<void> pump(
      WidgetTester tester, {
      String role = 'owner',
      List<String> perms = const [],
    }) async {
      tallScreen(tester);
      auth = FakeAuthCubit(readyAs(role, perms));
      router = buildRouter(auth: auth);
      alerts = FakeAlertsAccess(
        pages: [
          [alertItem(_a1)],
        ],
        unseen: 1,
      );
      final sync = FakeSyncAccess()
        ..registrations = FakeRegistrationsAccess([registrationRow(_a2)]);
      await tester.pumpWidget(
        TeacherApp(router: router, auth: auth, sync: sync, alerts: alerts),
      );
      await tester.pumpAndSettle();
    }

    String location() =>
        router.routerDelegate.currentConfiguration.uri.toString();

    testWidgets(
      'the bell shows unseen, opens the page, and the badge clears on return',
      (tester) async {
        await pump(tester);
        expect(find.text('1'), findsWidgets);
        expect(find.byKey(const Key('alertsBadge')), findsOneWidget);
        await tester.tap(find.byKey(const Key('alertsBell')));
        await tester.pumpAndSettle();
        expect(find.byType(StaffAlertsPage), findsOneWidget);
        expect(alerts.seenCalls, [_a1]);
        router.pop();
        await tester.pumpAndSettle();
        expect(find.byType(StaffAlertsPage), findsNothing);
        expect(find.byKey(const Key('alertsBadge')), findsNothing);
      },
    );

    testWidgets('tapping a registration alert lands on the inbox', (
      tester,
    ) async {
      await pump(tester);
      await tester.tap(find.byKey(const Key('alertsBell')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('طلب تسجيل جديد'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('reg:$_a2')), findsOneWidget);
      expect(location(), isNotEmpty);
    });

    testWidgets('without an alerts service there is no bell', (tester) async {
      tallScreen(tester);
      auth = FakeAuthCubit(readyAs('owner'));
      router = buildRouter(auth: auth);
      await tester.pumpWidget(
        TeacherApp(router: router, auth: auth, sync: FakeSyncAccess()),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('alertsBell')), findsNothing);
    });
  });
}
