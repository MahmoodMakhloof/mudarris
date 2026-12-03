import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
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
    expect(find.text('ابحث عن امتحان المدرس…'), findsOneWidget);
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 120)),
    );
    await settleMonth(t);
    expect(
      find.text('تأكد أنك متصل بشبكة الـ Hotspot الخاصة بالمدرس'),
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
    expect(find.text('مقدرناش نتأكد من السيرفر'), findsOneWidget);
    expect(find.textContaining('مش بتتبعت للسيرفر'), findsOneWidget);
    await t.tap(find.byKey(const Key('lan-unverified-continue')));
    await settleMonth(t);
    expect(find.text('مقدرناش نتأكد من السيرفر'), findsNothing);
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
    expect(find.text('مقدرناش نتأكد من السيرفر'), findsNothing);
    expect(find.text('ابحث عن امتحان المدرس…'), findsOneWidget);
    expect(p.h.lanHttp.log, isEmpty);
    await _done(t, p);
  });

  testWidgets('failed verification is a hard refusal with no retry', (t) async {
    final p = await _open(t, serverSecret: List.filled(32, 9));
    _hear(p);
    await settleMonth(t);
    expect(find.textContaining('ده مش سيرفر المدرس'), findsOneWidget);
    expect(find.byKey(const Key('lan-retry')), findsNothing);
    expect(find.byKey(const Key('lan-unverified-continue')), findsNothing);
    expect(p.h.lanHttp.log.where((e) => e.url.path == '/auth'), isEmpty);
    await _done(t, p);
  });
}
