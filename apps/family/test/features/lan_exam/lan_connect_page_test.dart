import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:mudarris_family/app/app.dart';
import 'package:mudarris_family/features/lan_exam/lan_connect_page.dart';
import 'package:mudarris_family/features/lan_exam/lan_cubit.dart';
import 'package:mudarris_family/features/lan_exam/lan_discovery.dart';

import '../month/month_harness.dart' show settleMonth;
import 'lan_discovery_test.dart' show beacon;
import 'lan_harness.dart';

class _P {
  _P(this.h, this.src, this.cubit, this.router);
  final LanHarness h;
  final StreamController<LanDatagram> src;
  final LanCubit cubit;
  final GoRouter router;
}

/// The page inside a real go_router ShellRoute (as in the app).
Future<_P> _open(
  WidgetTester t, {
  bool drain = false,
  List<int>? serverSecret,
  Duration timeout = const Duration(seconds: 30),
}) async {
  t.view.physicalSize = const Size(800, 1600);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  // testWidgets answers every real HttpClient request with 400; this test
  // talks to an in-process server.
  HttpOverrides.global = null;
  final h = LanHarness();
  final src = StreamController<LanDatagram>.broadcast();
  late LanCubit cubit;
  await t.runAsync(() async {
    await h.setUp(serverSecret: serverSecret);
    if (drain) {
      for (var i = 0; i < 10; i++) {
        await h.store.takeChallenge(h.entry.entryId, 1);
      }
      h.fake.revokeDevice((await h.keyring.token(h.entry.entryId))!);
    }
    cubit = LanCubit(
      discovery: LanDiscovery(source: (_) => src.stream),
      store: h.store,
      client: h.client,
      keyring: h.keyring,
      searchTimeout: timeout,
    );
  });
  final router = GoRouter(
    initialLocation: '/lan',
    routes: [
      ShellRoute(
        builder: (context, state, child) => Scaffold(body: child),
        routes: [
          GoRoute(
            path: '/lan',
            builder: (context, state) =>
                BlocProvider.value(value: cubit, child: const LanConnectPage()),
          ),
        ],
      ),
    ],
  );
  addTearDown(() async {
    await cubit.close();
    await src.close();
    await h.tearDown();
  });
  await t.pumpWidget(FamilyApp(router: router));
  await t.runAsync(cubit.start);
  await settleMonth(t);
  return _P(h, src, cubit, router);
}

Future<void> _done(WidgetTester t, _P p) => t.runAsync(p.cubit.close);

void _hear(_P p) => p.src.add((
  data: beacon(tenant: 'tA', exam: p.h.lan.examId, port: p.h.lan.port),
  ip: fakeLanIp,
));

void main() {
  testWidgets('searching copy, then the hotspot hint after the timeout', (
    t,
  ) async {
    final p = await _open(t, timeout: const Duration(milliseconds: 50));
    expect(find.text('بندوّر على امتحان المدرس…'), findsOneWidget);
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 120)),
    );
    await settleMonth(t);
    expect(
      find.text('اتأكد إنك على الواي فاي (الـ Hotspot) بتاع المدرس'),
      findsOneWidget,
    );
    expect(p.cubit.state.phase, LanPhase.searching);
    await _done(t, p);
  });

  testWidgets('unverified: dialog (root navigator) then Continue logs in', (
    t,
  ) async {
    final p = await _open(t, drain: true);
    _hear(p);
    await settleMonth(t);
    expect(find.text('مقدرناش نتأكد من موبايل المدرس'), findsOneWidget);
    expect(find.textContaining('كودك السري مش بيتبعت'), findsOneWidget);
    await t.tap(find.byKey(const Key('lan-unverified-continue')));
    await settleMonth(t);
    expect(find.text('مقدرناش نتأكد من موبايل المدرس'), findsNothing);
    expect(p.cubit.state.phase, LanPhase.ready);
    expect(p.router.routeInformationProvider.value.uri.path, '/lan');
    await _done(t, p);
  });

  testWidgets('unverified: Cancel closes the dialog and searches again', (
    t,
  ) async {
    final p = await _open(t, drain: true);
    _hear(p);
    await settleMonth(t);
    await t.tap(find.byKey(const Key('lan-unverified-cancel')));
    await settleMonth(t);
    expect(find.text('مقدرناش نتأكد من موبايل المدرس'), findsNothing);
    expect(find.text('بندوّر على امتحان المدرس…'), findsOneWidget);
    expect(p.h.lanHttp.log, isEmpty);
    await _done(t, p);
  });

  testWidgets(
    'a fake server is refused (no login) and the search can be restarted',
    (t) async {
      final p = await _open(t, serverSecret: List.filled(32, 9));
      _hear(p);
      await settleMonth(t);
      expect(find.textContaining('ده مش موبايل المدرس'), findsOneWidget);
      // Not final: only that ip:port is skipped, the student can search again.
      expect(find.byKey(const Key('lan-retry')), findsOneWidget);
      expect(find.byKey(const Key('lan-unverified-continue')), findsNothing);
      expect(p.h.lanHttp.log.where((e) => e.url.path == '/auth'), isEmpty);
      await _done(t, p);
    },
  );

  testWidgets('unreachable: retry action and the hotspot copy', (t) async {
    final p = await _open(t);
    p.h.lanHttp.intercept = (r, b) =>
        r.url.path == '/api/lan-proof' ? http.Response('x', 503) : null;
    _hear(p);
    await settleMonth(t);
    expect(
      find.text(
        'مش قادرين نوصل لموبايل المدرس. اتأكد إنك على شبكة الـ Hotspot وجرّب تاني',
      ),
      findsOneWidget,
    );
    expect(find.byKey(const Key('lan-retry')), findsOneWidget);
    expect(find.textContaining('ده مش موبايل المدرس'), findsNothing);
    await _done(t, p);
  });

  testWidgets('stale credentials: copy and retry action', (t) async {
    final p = await _open(t, serverSecret: testBytes(1));
    await t.runAsync(() async {
      await p.h.putCredentials(secrets: {5: testBytes(5), 4: testBytes(4)});
      p.h.fake.revokeDevice((await p.h.keyring.token(p.h.entry.entryId))!);
    });
    _hear(p);
    await settleMonth(t);
    expect(
      find.text(
        'بيانات الامتحان على موبايلك قديمة. اتصل بالإنترنت وافتح التطبيق، وبعدين جرّب تاني',
      ),
      findsOneWidget,
    );
    expect(find.byKey(const Key('lan-retry')), findsOneWidget);
    await _done(t, p);
  });
}
