import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:web_socket_channel/io.dart';

import '../http/token_provider.dart';

/// The `/sync/ws` "pull now" client (`docs/SYNC_PROTOCOL.md`, WebSocket section).
///
/// Data never travels over the socket: [heads] only says when to pull the feed.
///
/// - Fetches the access token *before* connecting, then sends exactly one frame,
///   `{"type":"auth","token":"<access>"}`, as soon as the socket is open (the server
///   closes `4401` if it is not there within 5 s). Nothing is ever sent after it.
/// - Emits the `seq` of every `hello` and `changes` frame on [heads] (a `changes`
///   frame may arrive before `hello`; both are treated the same).
/// - On a reconnect (any connection after the first attempt of this instance) emits
///   `-1` first, meaning "pull now whatever the cursor" ("after every connect, pull").
/// - Close `4401`: calls [refresh] once, then reconnects with the new token. Repeated
///   `4401`s back off like any other failure (a user who must still change their
///   password is refused again and again; ruling P3-26e). If [refresh] returns
///   `false` the session is gone and the socket stops for good (call [start] again
///   after a new login). If [refresh] throws (offline), it is retried after backoff.
/// - Close `1011`, `1009`, `1006`, a normal close, a failed connect, no `hello`
///   within [authTimeout], or a missed client ping: reconnect with backoff and the
///   same token, without refreshing.
/// - Heartbeat: `dart:io` answers the server's pings with pongs automatically; the
///   client also pings every [pingInterval] (25 s) and drops a socket that misses a
///   pong, so a half-open connection is noticed before the server's 30 s tick.
/// - Backoff: attempt `n` (consecutive failures, reset by a `hello`) waits
///   [exponentialBackoff] `(n)`: 1, 2, 4, 8, 16, 32, 60, 60 ... s, with +-20% jitter.
///
/// IO-only: built on `dart:io` (`package:web_socket_channel/io.dart`), so it runs on
/// Android, iOS and the host VM, not on the web.
///
/// Tokens are never logged.
class SyncSocket {
  SyncSocket({
    required Uri wsUrl,
    required Future<String?> Function() accessToken,
    required Future<bool> Function() refresh,
    Duration authTimeout = const Duration(seconds: 5),
    Duration pingInterval = const Duration(seconds: 25),
    Duration Function(int attempt)? backoff,
  }) : _wsUrl = wsUrl,
       _accessToken = accessToken,
       _refresh = refresh,
       _authTimeout = authTimeout,
       _pingInterval = pingInterval,
       _backoff = backoff ?? _jittered(Random());

  /// A socket for a staff session: [TokenProvider.accessToken] supplies the token,
  /// and a `4401` calls [TokenProvider.refreshAfter401] (single-flight in
  /// `StaffTokenManager`); a `null` from it means the session ended.
  factory SyncSocket.forStaff({
    required Uri apiBaseUrl,
    required TokenProvider tokens,
    Duration authTimeout = const Duration(seconds: 5),
    Duration pingInterval = const Duration(seconds: 25),
    Duration Function(int attempt)? backoff,
  }) => SyncSocket(
    wsUrl: wsUrlFor(apiBaseUrl),
    accessToken: tokens.accessToken,
    refresh: () async => await tokens.refreshAfter401() != null,
    authTimeout: authTimeout,
    pingInterval: pingInterval,
    backoff: backoff,
  );

  /// The socket URL for an API base URL: `https` becomes `wss` (`http` becomes
  /// `ws`) and `/sync/ws` is appended *after* the base path (ruling P3-1):
  /// `https://mudarris.online/api` gives `wss://mudarris.online/api/sync/ws`.
  static Uri wsUrlFor(Uri apiBaseUrl) => Uri(
    scheme: switch (apiBaseUrl.scheme) {
      'https' || 'wss' => 'wss',
      'http' || 'ws' => 'ws',
      final s => throw ArgumentError.value(s, 'apiBaseUrl', 'not http(s)'),
    },
    host: apiBaseUrl.host,
    port: apiBaseUrl.hasPort ? apiBaseUrl.port : null,
    pathSegments: [
      ...apiBaseUrl.pathSegments.where((s) => s.isNotEmpty),
      'sync',
      'ws',
    ],
  );

  /// The one frame the client ever sends.
  static String authFrame(String token) =>
      jsonEncode({'type': 'auth', 'token': token});

  /// Delay before reconnect attempt [attempt] (1-based): `min(60, 2^(attempt-1))`
  /// seconds; with [jitter], scaled by a random factor in [0.8, 1.2] and capped at
  /// 60 s.
  static Duration exponentialBackoff(int attempt, {Random? jitter}) {
    final a = attempt < 1 ? 1 : attempt;
    final seconds = a > 7 ? 60 : min(60, 1 << (a - 1));
    final base = Duration(seconds: seconds);
    if (jitter == null) return base;
    final d = base * (0.8 + 0.4 * jitter.nextDouble());
    return d > _maxBackoff ? _maxBackoff : d;
  }

  static const _maxBackoff = Duration(seconds: 60);
  static const _closeUnauthorized = 4401;

  static Duration Function(int) _jittered(Random r) =>
      (a) => exponentialBackoff(a, jitter: r);

  final Uri _wsUrl;
  final Future<String?> Function() _accessToken;
  final Future<bool> Function() _refresh;
  final Duration _authTimeout;
  final Duration _pingInterval;
  final Duration Function(int attempt) _backoff;

  final _heads = StreamController<int>.broadcast();
  final _ended = StreamController<void>.broadcast();

  /// Bumped by [start] and [stop]; a loop whose generation is stale does nothing.
  int _gen = 0;
  bool _running = false;
  bool _attemptedBefore = false;
  IOWebSocketChannel? _channel;
  Completer<void>? _wake;

  /// The URL this socket connects to.
  Uri get wsUrl => _wsUrl;

  /// `seq` of every `hello`/`changes` frame; `-1` after a reconnect ("pull now").
  ///
  /// `-1` is emitted on every connection after this instance's first attempt
  /// (including a [start] after [stop]). Consumers must treat it as an
  /// **unconditional pull**, never compare it with a cursor; any other value means
  /// "pull if greater than the cursor".
  Stream<int> get heads => _heads.stream;

  /// Emits once each time the socket gives up on its own because [refresh] returned
  /// `false` (the session is gone; [isRunning] is then `false`). Not emitted by
  /// [stop] or [dispose]. Restart with [start] after the next login (the
  /// coordinator does this on its next `AuthState.ready` transition).
  Stream<void> get ended => _ended.stream;

  /// Whether the socket is connected or trying to connect.
  bool get isRunning => _running;

  /// Starts connecting in the background; does nothing if already running.
  /// Never throws for network or auth failures (they are retried).
  Future<void> start() async {
    if (_heads.isClosed) throw StateError('SyncSocket was disposed');
    if (_running) return;
    _running = true;
    final gen = ++_gen;
    unawaited(_run(gen));
  }

  /// Closes the socket (code `1000`) and cancels any pending reconnect.
  Future<void> stop() async {
    _running = false;
    _gen++;
    _wakeUp();
    final ch = _channel;
    _channel = null;
    if (ch != null) {
      try {
        await ch.sink.close(1000).timeout(const Duration(seconds: 2));
      } catch (_) {
        // Already closed or the peer is gone: nothing left to do.
      }
    }
  }

  /// [stop], then closes [heads] and [ended]. The socket cannot be restarted.
  Future<void> dispose() async {
    await stop();
    await _heads.close();
    await _ended.close();
  }

  bool _live(int gen) => gen == _gen;

  void _wakeUp() {
    final w = _wake;
    _wake = null;
    if (w != null && !w.isCompleted) w.complete();
  }

  Future<void> _sleep(Duration d) {
    if (d <= Duration.zero) return Future<void>.value();
    final w = _wake = Completer<void>();
    final t = Timer(d, () {
      if (!w.isCompleted) w.complete();
    });
    return w.future.whenComplete(t.cancel);
  }

  Future<void> _run(int gen) async {
    var attempt = 0;
    var needRefresh = false;
    while (_live(gen)) {
      var refreshed = false;
      if (attempt > 0) {
        await _sleep(_backoff(attempt));
        if (!_live(gen)) return;
      }

      if (needRefresh) {
        final bool ok;
        try {
          ok = await _refresh();
        } catch (_) {
          // Offline or a server error: the session may still be fine. Retry later.
          if (!_live(gen)) return;
          attempt++;
          continue;
        }
        if (!_live(gen)) return;
        if (!ok) return _end(gen);
        needRefresh = false;
        refreshed = true;
      }

      final String? token;
      try {
        token = await _accessToken();
      } catch (_) {
        if (!_live(gen)) return;
        attempt++;
        continue;
      }
      if (!_live(gen)) return;
      if (token == null) {
        // No token yet: refresh right away. If a refresh just "succeeded" and
        // still left no token, count a failure so this cannot spin.
        if (refreshed) attempt++;
        needRefresh = true;
        continue;
      }

      final reconnect = _attemptedBefore;
      _attemptedBefore = true;
      final outcome = await _session(gen, token, reconnect);
      if (!_live(gen)) return;
      if (outcome.gotHello) attempt = 0;
      attempt++;
      if (outcome.closeCode == _closeUnauthorized) needRefresh = true;
    }
  }

  void _end(int gen) {
    if (!_live(gen)) return;
    _running = false;
    if (!_ended.isClosed) _ended.add(null);
  }

  /// One connection: connect, authenticate, relay frames until it closes.
  Future<({bool gotHello, int? closeCode})> _session(
    int gen,
    String token,
    bool reconnect,
  ) async {
    final ch = IOWebSocketChannel.connect(
      _wsUrl,
      pingInterval: _pingInterval,
      connectTimeout: _authTimeout,
    );
    try {
      await ch.ready;
    } catch (_) {
      return (gotHello: false, closeCode: null);
    }
    if (!_live(gen)) {
      unawaited(ch.sink.close(1000).catchError((_) {}));
      return (gotHello: false, closeCode: null);
    }
    _channel = ch;

    var gotHello = false;
    var firstFrame = true;
    final done = Completer<void>();
    final helloTimer = Timer(_authTimeout, () {
      // No hello in time: treat as a dead connection (no refresh, just backoff).
      if (!gotHello) ch.sink.close(1000).catchError((_) {});
    });

    final sub = ch.stream.listen(
      (data) {
        if (!_live(gen)) return;
        final seq = _seqOf(data);
        if (seq == null) return;
        if (firstFrame) {
          firstFrame = false;
          if (reconnect) _heads.add(-1);
        }
        if (seq.$1 == 'hello') {
          gotHello = true;
          helloTimer.cancel();
        }
        _heads.add(seq.$2);
      },
      onError: (_) {},
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
      cancelOnError: false,
    );

    try {
      ch.sink.add(authFrame(token));
    } catch (_) {
      // The socket closed under us; onDone reports it.
    }

    await done.future;
    helloTimer.cancel();
    await sub.cancel();
    if (identical(_channel, ch)) _channel = null;
    return (gotHello: gotHello, closeCode: ch.closeCode);
  }

  /// `(type, seq)` of a `hello`/`changes` frame; `null` for anything else.
  static (String, int)? _seqOf(Object? data) {
    if (data is! String) return null;
    final Object? j;
    try {
      j = jsonDecode(data);
    } on FormatException {
      return null;
    }
    if (j is! Map) return null;
    final type = j['type'];
    final seq = j['seq'];
    if ((type == 'hello' || type == 'changes') && seq is int) {
      return (type as String, seq);
    }
    return null;
  }
}
