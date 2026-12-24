import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_family/core/labels.dart';
import 'package:mudarris_family/features/lan_exam/lan_client.dart';
import 'package:mudarris_family/features/lan_exam/lan_connect_page.dart';
import 'package:mudarris_family/features/lan_exam/lan_cubit.dart';
import 'package:mudarris_family/features/lan_exam/lan_discovery.dart';
import 'package:mudarris_family/l10n/gen/app_localizations.dart';
import 'package:mudarris_family/platform/wifi_binder.dart';

import '../lan_exam/lan_discovery_test.dart' show beacon;
import '../lan_exam/lan_harness.dart';

const _fakeIp = '192.168.43.2';

class _Wifi implements WifiBinder {
  final calls = <String>[];
  @override
  Future<bool> bind() async {
    calls.add('bind');
    return true;
  }

  @override
  Future<bool> unbind() async {
    calls.add('unbind');
    return true;
  }

  @override
  Future<bool> openNetworks() async {
    calls.add('open');
    return true;
  }
}

class _B {
  _B(this.h, this.src, this.cubit, this.wifi);
  final LanHarness h;
  final StreamController<LanDatagram> src;
  final LanCubit cubit;
  final _Wifi wifi;

  void hear(String ip) => src.add((
    data: beacon(tenant: 'tA', exam: h.lan.examId, port: h.lan.port),
    ip: ip,
  ));

  int proofRequests(String host) => h.lanHttp.log
      .where((e) => e.url.path == '/api/lan-proof' && e.url.host == host)
      .length;
  int count(String path) =>
      h.lanHttp.log.where((e) => e.url.path == path).length;
}

Future<_B> _boot({Duration maxWait = const Duration(minutes: 10)}) async {
  final h = LanHarness();
  await h.setUp(maxWait: maxWait);
  final src = StreamController<LanDatagram>.broadcast();
  final wifi = _Wifi();
  final cubit = LanCubit(
    discovery: LanDiscovery(source: (_) => src.stream),
    store: h.store,
    client: h.client,
    keyring: h.keyring,
    wifi: wifi,
  );
  addTearDown(() async {
    await cubit.close();
    await src.close();
    await h.tearDown();
  });
  // The second address is a spoofer: its proof is wrong.
  h.lanHttp.intercept = (r, body) =>
      r.url.host == _fakeIp && r.url.path == '/api/lan-proof'
      ? http.Response(
          '{"tenantId":"tA","version":1,"proof":"AAAA"}',
          200,
          headers: {'content-type': 'application/json'},
        )
      : null;
  return _B(h, src, cubit, wifi);
}

Future<void> _until(LanCubit c, LanPhase p) => c.stream
    .firstWhere((s) => s.phase == p)
    .timeout(const Duration(seconds: 5));

void main() {
  // testWidgets answers every real HttpClient request with 400; these tests
  // talk to an in-process server.
  setUpAll(() => HttpOverrides.global = null);

  group('A-I1: Wi-Fi binding', () {
    test('start binds to Wi-Fi; close without a kiosk unbinds', () async {
      final b = await _boot();
      await b.cubit.start();
      expect(b.wifi.calls, ['bind']);
      await b.cubit.close();
      expect(b.wifi.calls, ['bind', 'unbind']);
    });

    test('close after a session leaves the unbind to the kiosk', () async {
      final b = await _boot();
      await b.cubit.start();
      b.hear(fakeLanIp);
      await _until(b.cubit, LanPhase.ready);
      await b.cubit.close();
      expect(b.wifi.calls, ['bind'], reason: 'the kiosk owns the release');
    });

    test('a retry binds again (idempotent), never unbinds', () async {
      final b = await _boot();
      await b.cubit.start();
      await b.cubit.start();
      expect(b.wifi.calls, ['bind', 'bind']);
    });
  });

  group('A-I2: many servers, one verify at a time', () {
    test(
      'a spoofer first does not win: the real server still logs in',
      () async {
        final b = await _boot();
        await b.cubit.start();
        b.hear(_fakeIp);
        b.hear(fakeLanIp);
        await _until(b.cubit, LanPhase.ready);
        expect(b.cubit.state.server!.ip, fakeLanIp);
        expect(b.proofRequests(_fakeIp), 1);
      },
    );

    test('a failed verify is not final: a later real beacon is used', () async {
      final b = await _boot();
      await b.cubit.start();
      b.hear(_fakeIp);
      await _until(b.cubit, LanPhase.refused);
      expect(b.cubit.state.problem, LanProblem.fakeServer);
      b.hear(fakeLanIp);
      await _until(b.cubit, LanPhase.ready);
      expect(b.cubit.state.server!.ip, fakeLanIp);
      // Only that ip:port was marked bad: it is never verified twice.
      expect(b.proofRequests(_fakeIp), 1);
    });

    test(
      'two beacons in a row start exactly one verify and one login',
      () async {
        final b = await _boot();
        await b.cubit.start();
        b.hear(fakeLanIp);
        b.hear('192.168.43.3');
        await _until(b.cubit, LanPhase.ready);
        await Future<void>.delayed(const Duration(milliseconds: 150));
        expect(b.count('/api/lan-proof'), 1);
        expect(b.count('/auth'), 1);
      },
    );
  });

  group('A-I3: each 403 has its own result', () {
    // «Another phone has the exam» is asked again for a while: the teacher may let the student carry on here.
    const maxWait = Duration(seconds: 7);

    Future<LoginKind> kindFor(String body) async {
      final h = LanHarness();
      await h.setUp(maxWait: maxWait);
      addTearDown(h.tearDown);
      h.lanHttp.intercept = (r, b) =>
          r.method == 'POST' && r.url.path == '/auth'
          ? http.Response(body, 403)
          : null;
      return (await h.client.login(h.lan, h.entry)).kind;
    }

    test('error codes map to their own kind', () async {
      expect(
        await kindFor('{"error":"exam_not_running"}'),
        LoginKind.examNotRunning,
      );
      expect(await kindFor('{"error":"on_paper"}'), LoginKind.onPaper);
      expect(await kindFor('{"error":"blocked"}'), LoginKind.blocked);
      expect(
        await kindFor('{"error":"already_submitted"}'),
        LoginKind.alreadySubmitted,
      );
      expect(
        await kindFor('{"error":"already_in_exam"}'),
        LoginKind.alreadyInExam,
      );
      // An unknown or unreadable 403 is still the safe "not running".
      expect(await kindFor('{"error":"zzz"}'), LoginKind.examNotRunning);
      expect(await kindFor('nope'), LoginKind.examNotRunning);
    });

    test('the cubit turns each into its own problem', () async {
      for (final (code, problem) in [
        ('already_in_exam', LanProblem.alreadyInExam),
        ('blocked', LanProblem.blocked),
        ('on_paper', LanProblem.onPaper),
        ('already_submitted', LanProblem.alreadySubmitted),
      ]) {
        final b = await _boot(maxWait: maxWait);
        final inner = b.h.lanHttp.intercept;
        b.h.lanHttp.intercept = (r, body) =>
            r.method == 'POST' && r.url.path == '/auth'
            ? http.Response('{"error":"$code"}', 403)
            : inner?.call(r, body);
        await b.cubit.start();
        b.hear(fakeLanIp);
        await b.cubit.stream
            .firstWhere(
              (s) => s.phase == LanPhase.failed || s.phase == LanPhase.refused,
            )
            .timeout(const Duration(seconds: 5));
        expect(b.cubit.state.problem, problem, reason: code);
      }
    });

    testWidgets('already_in_exam shows its own Arabic text, with retry', (
      t,
    ) async {
      final b = (await t.runAsync(() => _boot(maxWait: maxWait)))!;
      final inner = b.h.lanHttp.intercept;
      b.h.lanHttp.intercept = (r, body) =>
          r.method == 'POST' && r.url.path == '/auth'
          ? http.Response('{"error":"already_in_exam"}', 403)
          : inner?.call(r, body);
      await t.pumpWidget(
        MaterialApp(
          theme: MdTheme.light(),
          locale: const Locale('ar'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: BlocProvider.value(
            value: b.cubit,
            child: const LanConnectPage(),
          ),
        ),
      );
      await t.runAsync(b.cubit.start);
      b.hear(fakeLanIp);
      for (var i = 0; i < 10; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 60)),
        );
        await t.pump(const Duration(milliseconds: 50));
      }
      expect(find.text(lanAlreadyInExam), findsOneWidget);
      expect(find.byKey(const Key('lan-retry')), findsOneWidget);
    });
  });
}
