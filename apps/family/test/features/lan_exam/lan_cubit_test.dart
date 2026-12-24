import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mudarris_api/mudarris_api.dart' show FamilyScope;
import 'package:mudarris_family/features/lan_exam/lan_client.dart';
import 'package:mudarris_family/features/lan_exam/lan_credentials_store.dart';
import 'package:mudarris_family/features/lan_exam/lan_cubit.dart';
import 'package:mudarris_family/features/lan_exam/lan_discovery.dart';

import 'lan_discovery_test.dart' show beacon;
import 'lan_harness.dart';

class Boot {
  Boot(this.h, this.src, this.cubit);
  final LanHarness h;
  final StreamController<LanDatagram> src;
  final LanCubit cubit;
  void hear({String ip = fakeLanIp}) => src.add((
    data: beacon(tenant: 'tA', exam: h.lan.examId, port: h.lan.port),
    ip: ip,
  ));
}

/// `refreshIfLow` never answers: an offline phone on the hotspot.
class HangingStore extends LanCredentialsStore {
  HangingStore(LanHarness h) : super(db: h.db, api: h.api, keyring: h.keyring);
  @override
  Future<bool> refreshIfLow(String entryId) => Completer<bool>().future;
}

Future<Boot> boot({
  List<int>? serverSecret,
  bool fetch = true,
  bool hangingRefresh = false,
  Duration timeout = const Duration(seconds: 30),
}) async {
  final h = LanHarness();
  await h.setUp(serverSecret: serverSecret, fetch: fetch);
  final src = StreamController<LanDatagram>();
  final cubit = LanCubit(
    discovery: LanDiscovery(source: (_) => src.stream),
    store: hangingRefresh ? HangingStore(h) : h.store,
    client: h.client,
    keyring: h.keyring,
    searchTimeout: timeout,
  );
  addTearDown(() async {
    await cubit.close();
    await src.close();
    await h.tearDown();
  });
  return Boot(h, src, cubit);
}

Future<void> until(LanCubit c, LanPhase p) => c.stream
    .firstWhere((s) => s.phase == p)
    .timeout(const Duration(seconds: 5));

/// The first verify throws (host not allowed, store error); the rest pass.
class _ThrowsOnce extends LanClient {
  _ThrowsOnce(LanClient real, this.calls, LanHarness h)
    : super(
        http: h.lanHttp,
        store: h.store,
        deviceId: LanDeviceId(h.kv),
        delay: (_) async {},
      );
  final List<String> calls;
  @override
  Future<VerifyResult> verify(
    LanServer s, {
    required String entryId,
    int? version,
  }) {
    calls.add(s.ip);
    if (calls.length == 1) throw StateError('store error');
    return super.verify(s, entryId: entryId, version: version);
  }
}

void main() {
  test('beacon -> verified -> session', () async {
    final b = await boot();
    await b.cubit.start();
    b.hear();
    await until(b.cubit, LanPhase.ready);
    expect(b.cubit.state.examUrl!.path, '/exam');
    expect(b.cubit.state.entry!.entryId, b.h.entry.entryId);
    final ticket = (await b.h.store.ticket(b.h.entry.entryId, 1))!;
    expect(b.h.lanHttp.everything, isNot(contains(ticket)));
  });

  test(
    'wrong secret: refused (that ip:port is skipped), no login is attempted',
    () async {
      final b = await boot(serverSecret: List.filled(32, 9));
      await b.cubit.start();
      b.hear();
      await until(b.cubit, LanPhase.refused);
      expect(b.cubit.state.problem, LanProblem.fakeServer);
      expect(b.h.lanHttp.log.where((e) => e.url.path == '/auth'), isEmpty);
    },
  );

  // Tickets held, every challenge used, and offline: nothing to verify with.
  Future<Boot> drained() async {
    final b = await boot();
    for (var i = 0; i < 10; i++) {
      await b.h.store.takeChallenge(b.h.entry.entryId, 1);
    }
    b.h.fake.revokeDevice((await b.h.keyring.token(b.h.entry.entryId))!);
    return b;
  }

  test('no challenges: asks to confirm; confirm logs in', () async {
    final b = await drained();
    await b.cubit.start();
    b.hear();
    await until(b.cubit, LanPhase.confirmUnverified);
    expect(b.h.lanHttp.log, isEmpty);
    await b.cubit.confirmUnverified();
    expect(b.cubit.state.phase, LanPhase.ready);
  });

  test('no challenges: cancel resets and sends nothing', () async {
    final c = await drained();
    await c.cubit.start();
    c.hear();
    await until(c.cubit, LanPhase.confirmUnverified);
    c.cubit.cancel();
    expect(c.cubit.state.phase, LanPhase.searching);
    expect(c.h.lanHttp.log, isEmpty);
  });

  test('start refreshes credentials when challenges are low', () async {
    final b = await boot(fetch: false);
    await b.cubit.start();
    for (var i = 0; i < 100; i++) {
      if (await b.h.store.challengeCount(b.h.entry.entryId) == 10) break;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(await b.h.store.challengeCount(b.h.entry.entryId), 10);
  });

  test('30 s hint flag is raised after the timeout', () async {
    final b = await boot(timeout: const Duration(milliseconds: 30));
    await b.cubit.start();
    expect(b.cubit.state.timedOut, isFalse);
    await b.cubit.stream.firstWhere((s) => s.timedOut);
    expect(b.cubit.state.phase, LanPhase.searching);
  });

  test('both codes of one child are one student: nothing to choose', () async {
    final b = await boot();
    final e = b.h.entry;
    await b.h.keyring.add(
      await b.h.api.redeem(
        b.h.fake.issueCode(
          e.scope == FamilyScope.student
              ? FamilyScope.parent
              : FamilyScope.student,
          studentId: e.studentId,
          studentName: e.studentName,
          tenantId: e.tenantId,
          tenantName: e.tenantName,
        ),
      ),
      'x',
    );
    await b.cubit.start();
    b.hear();
    await b.cubit.stream.firstWhere((s) => s.phase != LanPhase.searching);
    expect(b.cubit.state.phase, isNot(LanPhase.choosing));
    expect(b.cubit.state.entry!.scope, FamilyScope.student);
  });

  test(
    'a wrong-tenant beacon changes nothing; two keys of a tenant: choose',
    () async {
      final b = await boot();
      final second = await b.h.keyring.add(
        (await b.h.api.redeem(
          b.h.fake.issueCode(
            // second child at the same teacher
            b.h.entry.scope,
            studentId: 's-second',
            studentName: 'منى',
            tenantId: 'tA',
            tenantName: 'أ. سامي',
          ),
        )),
        'x',
      );
      await b.cubit.start();
      b.src.add((data: beacon(tenant: 'tZ'), ip: fakeLanIp));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(b.cubit.state.phase, LanPhase.searching);
      b.hear();
      await until(b.cubit, LanPhase.choosing);
      expect(b.cubit.state.choices.map((e) => e.entryId).toSet(), {
        b.h.entry.entryId,
        second.entryId,
      });
      await b.cubit.choose(b.h.entry);
      expect(b.cubit.state.phase, LanPhase.ready);
    },
  );

  test('exam not running and network failure end in failed', () async {
    final b = await boot();
    b.h.server!.examRunning = false;
    await b.cubit.start();
    b.hear();
    await until(b.cubit, LanPhase.failed);
    expect(b.cubit.state.problem, LanProblem.examNotRunning);
  });

  test('202 shows awaitingApproval then ready', () async {
    final b = await boot();
    var n = 0;
    b.h.lanHttp.intercept = (r, body) =>
        r.method == 'POST' && r.url.path == '/auth' && ++n == 1
        ? http.Response(
            '{"status":"awaiting_approval","pollAfterMs":1000}',
            202,
          )
        : null;
    final phases = <LanPhase>[];
    final sub = b.cubit.stream.listen((s) => phases.add(s.phase));
    await b.cubit.start();
    b.hear();
    await until(b.cubit, LanPhase.ready);
    await sub.cancel();
    expect(phases, contains(LanPhase.awaitingApproval));
  });

  test('a second phone waits for the teacher, and a refusal says so', () async {
    final b = await boot();
    var n = 0;
    b.h.lanHttp.intercept = (r, body) =>
        r.method != 'POST' || r.url.path != '/auth'
        ? null
        : http.Response(
            ++n == 1 ? '{"error":"already_in_exam"}' : '{"error":"rejected"}',
            403,
          );
    final waits = <bool>[];
    final sub = b.cubit.stream.listen((s) {
      if (s.phase == LanPhase.awaitingApproval) waits.add(s.otherPhone);
    });
    await b.cubit.start();
    b.hear();
    await until(b.cubit, LanPhase.failed);
    await sub.cancel();
    expect(waits, [true]);
    expect(b.cubit.state.problem, LanProblem.rejected);
  });

  test(
    'start listens at once; a hung online refresh does not block it',
    () async {
      final b = await boot(hangingRefresh: true);
      await b.cubit.start().timeout(const Duration(seconds: 2));
      b.hear();
      await until(b.cubit, LanPhase.ready);
    },
  );

  test(
    'unreachable server: failed with the network-of-teacher problem',
    () async {
      final b = await boot();
      b.h.lanHttp.intercept = (r, body) =>
          r.url.path == '/api/lan-proof' ? http.Response('busy', 503) : null;
      await b.cubit.start();
      b.hear();
      await until(b.cubit, LanPhase.failed);
      expect(b.cubit.state.problem, LanProblem.unreachable);
    },
  );

  test(
    'a verify that throws skips that server; the next one is tried',
    () async {
      final b = await boot();
      final calls = <String>[];
      final cubit = LanCubit(
        discovery: LanDiscovery(source: (_) => b.src.stream),
        store: b.h.store,
        client: _ThrowsOnce(b.h.client, calls, b.h),
        keyring: b.h.keyring,
        searchTimeout: const Duration(seconds: 30),
      );
      addTearDown(cubit.close);
      await cubit.start();
      b.hear(ip: '192.168.43.2');
      b.hear();
      await until(cubit, LanPhase.ready);
      expect(calls, ['192.168.43.2', fakeLanIp], reason: 'bad one tried once');
    },
  );

  Future<Boot> stale() async {
    final b = await boot(fetch: false);
    // Phone holds v5 and v4 only (6 challenges: no low-water refresh).
    await b.h.putCredentials(secrets: {5: testBytes(5), 4: testBytes(4)});
    return b;
  }

  test('unknownVersion: one forced refresh online, then verified', () async {
    final b = await stale();
    // The fake API serves the right (v1) secret of tenant tA.
    b.h.server!.examRunning = true;
    await b.cubit.start();
    b.hear();
    await until(b.cubit, LanPhase.ready);
    final proofs = b.h.lanHttp.log.where((e) => e.url.path == '/api/lan-proof');
    expect(
      proofs.map((e) => e.url.queryParameters['version']),
      ['5', '4', '1'], // v5, v4 unknown, then the refreshed v1
    );
  });

  test('unknownVersion offline: stale-data message, retry possible', () async {
    final b = await stale();
    b.h.fake.revokeDevice((await b.h.keyring.token(b.h.entry.entryId))!);
    await b.cubit.start();
    b.hear();
    await until(b.cubit, LanPhase.failed);
    expect(b.cubit.state.problem, LanProblem.staleCredentials);
    expect(b.h.lanHttp.log.where((e) => e.url.path == '/auth'), isEmpty);
  });
}
