import 'dart:async';
import 'dart:math';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_api/testing.dart';
import 'package:test/test.dart';

/// Polls [cond] until it holds; fails after [timeout].
Future<void> eventually(
  bool Function() cond, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final end = DateTime.now().add(timeout);
  while (!cond()) {
    if (DateTime.now().isAfter(end)) fail('condition not met in $timeout');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  late FakeSocketServer server;
  late List<int> heads;
  late List<int> attempts;
  late String token;
  late int refreshCalls;
  late bool refreshResult;
  SyncSocket? socket;
  StreamSubscription<int>? sub;

  setUp(() async {
    server = await FakeSocketServer.start();
    heads = [];
    attempts = [];
    token = 't1';
    refreshCalls = 0;
    refreshResult = true;
  });

  tearDown(() async {
    await socket?.stop();
    await sub?.cancel();
    socket = null;
    sub = null;
    await server.close();
  });

  SyncSocket make({
    Duration authTimeout = const Duration(seconds: 5),
    Duration pingInterval = const Duration(seconds: 25),
    Uri? url,
  }) {
    final s = SyncSocket(
      wsUrl: url ?? server.url,
      accessToken: () async => token,
      refresh: () async {
        refreshCalls++;
        if (refreshResult) token = 't${refreshCalls + 1}';
        return refreshResult;
      },
      authTimeout: authTimeout,
      pingInterval: pingInterval,
      backoff: (attempt) {
        attempts.add(attempt);
        return Duration.zero;
      },
    );
    sub = s.heads.listen(heads.add);
    return socket = s;
  }

  group('wsUrlFor (ruling P3-1)', () {
    test('keeps the /api base path and switches to wss', () {
      expect(
        SyncSocket.wsUrlFor(Uri.parse('https://mudarris.online/api')),
        Uri.parse('wss://mudarris.online/api/sync/ws'),
      );
      expect(
        SyncSocket.wsUrlFor(Uri.parse('https://mudarris.online/api/')),
        Uri.parse('wss://mudarris.online/api/sync/ws'),
      );
    });

    test('http maps to ws and keeps the port', () {
      expect(
        SyncSocket.wsUrlFor(Uri.parse('http://127.0.0.1:3000')),
        Uri.parse('ws://127.0.0.1:3000/sync/ws'),
      );
    });
  });

  group('backoff', () {
    test('without jitter: 1, 2, 4, 8, 16, 32, 60, 60 s', () {
      expect([
        for (var a = 1; a <= 8; a++) SyncSocket.exponentialBackoff(a),
      ], [1, 2, 4, 8, 16, 32, 60, 60].map((s) => Duration(seconds: s)));
    });

    test('jitter stays within +-20% and never above 60 s', () {
      final r = Random(1);
      for (var a = 1; a <= 12; a++) {
        final base = SyncSocket.exponentialBackoff(a);
        for (var i = 0; i < 50; i++) {
          final d = SyncSocket.exponentialBackoff(a, jitter: r);
          expect(d >= base * 0.8, isTrue, reason: '$d for attempt $a');
          expect(d <= base * 1.2, isTrue, reason: '$d for attempt $a');
          expect(d <= const Duration(seconds: 60), isTrue);
        }
      }
    });

    test(
      'repeated failures ask for attempts 1..8 (1, 2, 4 ... 60, 60 s)',
      () async {
        server.closeAuthWith = 1011;
        final delays = <Duration>[];
        final s = SyncSocket(
          wsUrl: server.url,
          accessToken: () async => token,
          refresh: () async => true,
          backoff: (attempt) {
            attempts.add(attempt);
            delays.add(SyncSocket.exponentialBackoff(attempt));
            return Duration.zero;
          },
        );
        socket = s;
        await s.start();
        await eventually(() => attempts.length >= 8);
        await s.stop();
        expect(attempts.take(8), [1, 2, 3, 4, 5, 6, 7, 8]);
        expect(
          delays.take(8),
          [1, 2, 4, 8, 16, 32, 60, 60].map((s) => Duration(seconds: s)),
        );
      },
    );

    test('a hello resets the attempt counter', () async {
      final s = make();
      await s.start();
      await eventually(() => heads.isNotEmpty);
      server.closeWith(1011);
      await eventually(() => server.authFrames == 2 && heads.length >= 3);
      server.closeWith(1011);
      await eventually(() => server.authFrames == 3 && heads.length >= 5);
      expect(attempts, [1, 1]);
    });
  });

  test('the first frame is exactly the auth frame', () async {
    final s = make();
    await s.start();
    await eventually(() => server.authFrames == 1);
    expect(server.tokens, ['t1']);
    expect(server.framesPerConnection, [1]);
    // The literal bytes: one text frame, keys in this order.
    expect(SyncSocket.authFrame('t1'), '{"type":"auth","token":"t1"}');
  });

  test('hello 5 then changes 9 emit 5 and 9', () async {
    server.head = 5;
    final s = make();
    await s.start();
    await eventually(() => heads.length == 1);
    server.pushChanges(9);
    await eventually(() => heads.length == 2);
    expect(heads, [5, 9]);
  });

  test('a changes frame before hello is still emitted', () async {
    server
      ..holdHello = true
      ..head = 7;
    final s = make();
    await s.start();
    await eventually(() => server.authFrames == 1);
    // authFrames and the authenticated mark are set in the same synchronous
    // frame handler, so the socket is already authenticated here.
    server.pushChanges(6);
    await eventually(() => heads.length == 1);
    server.releaseHello();
    await eventually(() => heads.length == 2);
    expect(heads, [6, 7]);
  });

  test(
    'close 4401 refreshes once, reconnects and re-auths with the new token',
    () async {
      server.head = 3;
      final s = make();
      await s.start();
      await eventually(() => heads.length == 1);
      server.closeWith(4401);
      await eventually(() => server.authFrames == 2 && heads.length == 3);
      expect(refreshCalls, 1);
      expect(server.tokens, ['t1', 't2']);
      expect(heads, [3, -1, 3], reason: 'a reconnect emits -1 (pull now)');
      expect(server.closeCodes.first, 4401);
    },
  );

  test('a token rejected at auth (4401) is refreshed, then accepted', () async {
    server.acceptToken = (t) => t == 't2';
    final s = make();
    await s.start();
    await eventually(() => heads.isNotEmpty);
    expect(refreshCalls, 1);
    expect(server.tokens, ['t1', 't2']);
    expect(heads, [-1, 0]);
  });

  test('repeated 4401 backs off (password not changed yet)', () async {
    server.acceptToken = (_) => false;
    final s = make();
    await s.start();
    await eventually(() => attempts.length >= 4);
    await s.stop();
    expect(attempts.take(4), [1, 2, 3, 4]);
    expect(refreshCalls, greaterThanOrEqualTo(4));
  });

  test('4401 with a failed refresh stops for good', () async {
    refreshResult = false;
    server.acceptToken = (_) => false;
    final s = make();
    await s.start();
    await eventually(() => refreshCalls == 1);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(server.connections, 1);
    expect(s.isRunning, isFalse);
  });

  test('a refresh that throws (offline) is retried after backoff', () async {
    var calls = 0;
    final s = SyncSocket(
      wsUrl: server.url,
      accessToken: () async => token,
      refresh: () async {
        calls++;
        if (calls == 1) throw NetworkException('offline');
        token = 't2';
        return true;
      },
      backoff: (attempt) {
        attempts.add(attempt);
        return Duration.zero;
      },
    );
    socket = s;
    sub = s.heads.listen(heads.add);
    server.acceptToken = (t) => t == 't2';
    await s.start();
    await eventually(() => heads.isNotEmpty);
    expect(calls, 2);
    expect(server.tokens, ['t1', 't2']);
  });

  test(
    'close 1011 reconnects with the same token and does not refresh',
    () async {
      final s = make();
      await s.start();
      await eventually(() => heads.length == 1);
      server.closeWith(1011);
      await eventually(() => server.authFrames == 2 && heads.length == 3);
      expect(refreshCalls, 0);
      expect(server.tokens, ['t1', 't1']);
      expect(heads, [0, -1, 0]);
    },
  );

  test('close 1009 reconnects with backoff and does not refresh', () async {
    final s = make();
    await s.start();
    await eventually(() => heads.length == 1);
    server.closeWith(1009);
    await eventually(() => server.authFrames == 2);
    expect(refreshCalls, 0);
    expect(attempts, [1]);
  });

  test('no access token: refreshes before connecting', () async {
    var current = <String?>[null];
    final s = SyncSocket(
      wsUrl: server.url,
      accessToken: () async => current[0],
      refresh: () async {
        refreshCalls++;
        current = ['fresh'];
        return true;
      },
      backoff: (_) => Duration.zero,
    );
    socket = s;
    await s.start();
    await eventually(() => server.authFrames == 1);
    expect(refreshCalls, 1);
    expect(server.tokens, ['fresh']);
  });

  test('the client never sends a second frame after auth', () async {
    final s = make(pingInterval: const Duration(milliseconds: 30));
    await s.start();
    await eventually(() => heads.length == 1);
    for (var i = 1; i <= 5; i++) {
      server.pushChanges(i);
    }
    await eventually(() => heads.length == 6);
    server.closeWith(1011);
    await eventually(() => server.authFrames == 2 && heads.length >= 8);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(server.framesPerConnection, [1, 1]);
  });

  test('answers server heartbeats (pings) and stays connected', () async {
    await server.close();
    server = await FakeSocketServer.start(
      heartbeat: const Duration(milliseconds: 40),
    );
    final s = make();
    await s.start();
    await eventually(() => heads.length == 1);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(server.connections, 1);
    expect(server.closeCodes, [null]);
  });

  test(
    'no hello within authTimeout: closes and reconnects without refresh',
    () async {
      server.holdHello = true;
      final s = make(authTimeout: const Duration(milliseconds: 150));
      await s.start();
      await eventually(() => server.authFrames >= 2);
      expect(refreshCalls, 0);
      expect(server.tokens.take(2), ['t1', 't1']);
    },
  );

  test('a server that cannot be reached is retried with backoff', () async {
    final dead = server.url.replace(path: '/nope');
    final s = make(url: dead);
    await s.start();
    await eventually(() => attempts.length >= 3);
    expect(attempts.take(3), [1, 2, 3]);
  });

  test('stop() closes and does not reconnect', () async {
    final s = make();
    await s.start();
    await eventually(() => heads.length == 1);
    await s.stop();
    await eventually(() => server.closeCodes.first != null);
    expect(server.closeCodes.first, 1000);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(server.connections, 1);
    expect(s.isRunning, isFalse);
  });

  test('stop() during backoff cancels the pending reconnect', () async {
    final s = SyncSocket(
      wsUrl: server.url,
      accessToken: () async => token,
      refresh: () async => true,
      backoff: (_) => const Duration(seconds: 30),
    );
    socket = s;
    sub = s.heads.listen(heads.add);
    await s.start();
    await eventually(() => heads.length == 1);
    server.closeWith(1011);
    await eventually(() => server.closeCodes.first != null);
    final sw = Stopwatch()..start();
    await s.stop();
    expect(sw.elapsed, lessThan(const Duration(seconds: 2)));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(server.connections, 1);
  });

  test('start() after stop() connects again and emits -1', () async {
    final s = make();
    await s.start();
    await eventually(() => heads.length == 1);
    await s.stop();
    await s.start();
    await eventually(() => server.authFrames == 2 && heads.length == 3);
    expect(heads, [0, -1, 0]);
  });

  test('forStaff wires TokenProvider: 4401 calls refreshAfter401', () async {
    final tokens = _Tokens();
    final s = SyncSocket.forStaff(
      apiBaseUrl: server.url.replace(scheme: 'http', path: '/api'),
      tokens: tokens,
      backoff: (_) => Duration.zero,
    );
    socket = s;
    sub = s.heads.listen(heads.add);
    expect(s.wsUrl, server.url);
    server.acceptToken = (t) => t == 'b';
    await s.start();
    await eventually(() => heads.isNotEmpty);
    expect(tokens.refreshes, 1);
    expect(server.tokens, ['a', 'b']);
  });

  test('a failed refresh emits on ended; stop() does not', () async {
    refreshResult = false;
    server.acceptToken = (_) => false;
    final s = make();
    final ended = <void>[];
    final endedSub = s.ended.listen(ended.add);
    await s.start();
    await eventually(() => ended.length == 1);
    expect(s.isRunning, isFalse);
    // A new login: start() runs again; an explicit stop() is not an "ended".
    refreshResult = true;
    server.acceptToken = (_) => true;
    await s.start();
    await eventually(() => heads.isNotEmpty);
    await s.stop();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(ended, hasLength(1));
    await endedSub.cancel();
  });

  test('dispose() stops and closes heads and ended', () async {
    final s = make();
    var headsDone = false;
    var endedDone = false;
    s.heads.listen(null, onDone: () => headsDone = true);
    s.ended.listen(null, onDone: () => endedDone = true);
    await s.start();
    await eventually(() => heads.length == 1);
    await s.dispose();
    await eventually(() => headsDone && endedDone);
    expect(s.isRunning, isFalse);
    await eventually(() => server.closeCodes.first != null);
    expect(server.closeCodes.first, 1000);
    socket = null; // already disposed
  });
}

class _Tokens implements TokenProvider {
  String? current = 'a';
  int refreshes = 0;

  @override
  Future<String?> accessToken() async => current;

  @override
  Future<String?> refreshAfter401() async {
    refreshes++;
    return current = 'b';
  }
}
