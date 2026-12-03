import 'dart:async';
import 'dart:math' as math;

import 'package:mudarris_api/mudarris_api.dart';

import 'feed_applier.dart';
import 'sync_engine.dart';

/// The part of `SyncSocket` the coordinator uses (so tests can drive it without a
/// network).
abstract interface class SyncSocketPort {
  /// `seq` of every `hello`/`changes` frame; `-1` means "pull now, whatever the
  /// cursor" (unconditional).
  Stream<int> get heads;

  /// The socket gave up because the session is gone; restart it with [start] on the
  /// next login.
  Stream<void> get ended;
  Future<void> start();
  Future<void> stop();
  Future<void> dispose();
}

/// [SyncSocketPort] over the real [SyncSocket].
class SyncSocketAdapter implements SyncSocketPort {
  SyncSocketAdapter(this._socket);

  final SyncSocket _socket;

  @override
  Stream<int> get heads => _socket.heads;
  @override
  Stream<void> get ended => _socket.ended;
  @override
  Future<void> start() => _socket.start();
  @override
  Future<void> stop() => _socket.stop();
  @override
  Future<void> dispose() => _socket.dispose();
}

/// Runs flush and pull, one at a time, and turns every trigger into one coalesced
/// cycle:
///
/// - [syncNow] and [start]: flush, then pull;
/// - a socket head greater than the cursor, `-1`, the [pollInterval] timer and
///   [onResumed]: pull;
/// - after every flush: pull, or `resetAndPull` when the flush rejected, expired or
///   quarantined a command (ledger P3-7);
/// - a flush that answered with `retryAfter` is not repeated before it elapses.
class SyncCoordinator {
  SyncCoordinator({
    required Future<SendReport> Function() flush,
    required Future<PullReport> Function() pull,
    required Future<PullReport> Function() resetAndPull,
    required Future<int> Function() cursor,
    Future<void> Function()? markResetPending,
    Future<bool> Function()? resetPending,
    SyncSocketPort? socket,
    Future<SyncStatus> Function()? readStatus,
    Stream<SyncStatus>? engineStatus,
    Stream<void>? sendable,
    this.pollInterval = const Duration(seconds: 60),
    this.flushDebounce = const Duration(seconds: 1),
    DateTime Function()? now,
  }) : _sendable = sendable,
       _flush = flush,
       _pull = pull,
       _resetAndPull = resetAndPull,
       _cursor = cursor,
       _markReset = markResetPending,
       _isResetPending = resetPending,
       _socket = socket,
       _readStatus = readStatus,
       _engineStatus = engineStatus,
       _now = now ?? DateTime.now;

  /// The production wiring.
  factory SyncCoordinator.forSession({
    required SyncEngine engine,
    required FeedApplier applier,
    SyncSocket? socket,
    Duration pollInterval = const Duration(seconds: 60),
    Duration flushDebounce = const Duration(seconds: 1),
  }) => SyncCoordinator(
    flush: engine.flush,
    pull: applier.pullAll,
    resetAndPull: applier.resetAndPull,
    cursor: applier.cursor,
    markResetPending: applier.markResetPending,
    resetPending: applier.resetPending,
    socket: socket == null ? null : SyncSocketAdapter(socket),
    readStatus: engine.currentStatus,
    engineStatus: engine.status,
    sendable: engine.sendable,
    pollInterval: pollInterval,
    flushDebounce: flushDebounce,
  );

  final Future<SendReport> Function() _flush;
  final Future<PullReport> Function() _pull;
  final Future<PullReport> Function() _resetAndPull;
  final Future<int> Function() _cursor;

  /// Persist / read the "feed reset requested" flag (N1). Without them (tests) the
  /// flag lives in memory only.
  final Future<void> Function()? _markReset;
  final Future<bool> Function()? _isResetPending;
  bool _memReset = false;
  final SyncSocketPort? _socket;
  final Future<SyncStatus> Function()? _readStatus;
  final Stream<SyncStatus>? _engineStatus;
  final Stream<void>? _sendable;
  final DateTime Function() _now;

  /// Quiet time after the last local write before it is flushed (A-C1).
  final Duration flushDebounce;

  /// Foreground fallback pull interval (docs: 60 s).
  final Duration pollInterval;

  final _status = StreamController<SyncStatus>.broadcast();
  Stream<SyncStatus> get status => _status.stream;

  StreamSubscription<int>? _headsSub;
  StreamSubscription<void>? _endedSub;
  StreamSubscription<SyncStatus>? _statusSub;
  StreamSubscription<bool>? _readySub;
  StreamSubscription<void>? _sendableSub;
  Timer? _flushTimer;
  Timer? _poll;
  Timer? _retry;

  bool _started = false;
  bool _stopped = true;
  bool _paused = false;
  bool _socketEnded = false;
  bool _authBlocked = false;
  bool _flushStillWanted = false;

  bool _wantFlush = false;
  bool _forcePull = false;
  int _headTarget = -1;
  DateTime? _notBefore;
  Future<void>? _loop;
  bool _running = false;
  Future<void> _lifecycle = Future<void>.value();

  /// The last pull failure (null after a pull that worked).
  Object? lastPullError;

  /// The last failure of `socket.start()` (null when it worked).
  Object? lastSocketError;

  /// The report of the last pull that ran.
  PullReport? lastPull;

  /// Whether the socket reported that the session is gone and was not restarted yet.
  bool get socketEnded => _socketEnded;

  /// Starts (or, called again on a later `ready` transition, restarts) the sync: the
  /// socket is started every time, the poll timer runs, and one flush-and-pull cycle
  /// is requested.
  Future<void> start() async {
    await _begin();
    await _request(flush: true);
  }

  /// The synchronous-ish part of [start]: flags, subscriptions, timer and the socket.
  Future<void> _begin() async {
    _stopped = false;
    _authBlocked = false;
    _socketEnded = false;
    if (!_started) {
      _started = true;
      final socket = _socket;
      if (socket != null) {
        _headsSub = socket.heads.listen(_onHead);
        _endedSub = socket.ended.listen((_) => _socketEnded = true);
      }
      _statusSub = _engineStatus?.listen((st) => _status.add(_withPull(st)));
      _sendableSub = _sendable?.listen((_) => _onSendable());
    }
    if (!_paused) _startPoll();
    await _startSocket();
  }

  Future<void> _startSocket() async {
    try {
      await _socket?.start();
      lastSocketError = null;
    } on Object catch (e) {
      lastSocketError = e;
      await _publishStatus();
    }
  }

  /// Stops sync: timers, subscriptions and the socket connection. [start] resumes it.
  Future<void> stop() async {
    _stopped = true;
    _started = false;
    _poll?.cancel();
    _poll = null;
    _retry?.cancel();
    _retry = null;
    _flushTimer?.cancel();
    _flushTimer = null;
    await _sendableSub?.cancel();
    _sendableSub = null;
    await _headsSub?.cancel();
    await _endedSub?.cancel();
    await _statusSub?.cancel();
    _headsSub = _endedSub = _statusSub = null;
    await _socket?.stop();
    await _loop;
  }

  /// [stop], then releases the socket for good and closes [status].
  Future<void> dispose() async {
    await _readySub?.cancel();
    _readySub = null;
    await stop();
    await _socket?.dispose();
    await _status.close();
  }

  /// Starts on `true` and stops on `false`: the app feeds it "AuthState is ready".
  void bindReady(Stream<bool> ready) {
    _readySub?.cancel();
    _readySub = ready.listen((isReady) {
      // One chain: a quick true, false, true runs in order and cannot leak a
      // subscription or stop the socket the next start just opened.
      _lifecycle = _lifecycle.then((_) async {
        try {
          if (isReady) {
            await _begin();
            unawaited(_request(flush: true));
          } else {
            await stop();
          }
        } on Object catch (e) {
          lastSocketError = e;
        }
      });
    });
  }

  /// Flush, then pull. Completes when the cycle that handles this call is done.
  Future<void> syncNow() => _request(flush: true);

  /// The app is in the background: the 60 s fallback pause (the socket keeps its own
  /// connection).
  void onPaused() {
    _paused = true;
    _poll?.cancel();
    _poll = null;
  }

  /// The app is back in the foreground: pull now and restart the 60 s timer.
  Future<void> onResumed() {
    _paused = false;
    if (_started && !_stopped) _startPoll();
    return _request();
  }

  void _startPoll() {
    _poll?.cancel();
    _poll = Timer.periodic(pollInterval, (_) {
      _request(flush: _flushStillWanted);
    });
  }

  /// A local write added a sendable row: one flush after [flushDebounce] of quiet. The
  /// flush goes through [_request], so it coalesces with a running cycle and honours
  /// `retryAfter` (`_backedOff`), an auth block and the engine's photo holds.
  void _onSendable() {
    if (_stopped || !_started) return;
    _flushTimer?.cancel();
    _flushTimer = Timer(flushDebounce, () {
      _flushTimer = null;
      unawaited(_request(flush: true));
    });
  }

  void _onHead(int head) {
    if (_stopped) return;
    if (head < 0) {
      unawaited(_request());
      return;
    }
    _headTarget = math.max(_headTarget, head);
    unawaited(_request(pull: false));
  }

  /// Records what is wanted and makes sure the drain loop runs.
  Future<void> _request({bool flush = false, bool pull = true}) {
    if (_stopped) return Future<void>.value();
    if (flush) _wantFlush = true;
    if (pull) _forcePull = true;
    if (!_running) {
      _running = true;
      _loop = _drain();
    }
    return _loop!;
  }

  Future<void> _drain() async {
    while (!_stopped) {
      final wantFlush = _wantFlush;
      _wantFlush = false;
      var pull = _forcePull;
      _forcePull = false;
      var reset = false;

      if (wantFlush && !_authBlocked && !_backedOff()) {
        SendReport? rep;
        try {
          rep = await _flush();
        } on Object {
          rep = null;
          _scheduleRetry(const Duration(seconds: 2));
        }
        if (rep != null) {
          _afterFlush(rep);
          if (!rep.authRequired) {
            pull = true;
            if (rep.needsReset) await _markResetPending();
          }
        }
      }
      // A reset that was requested earlier and never swapped in (its fetch failed, or
      // the app restarted) is retried here, unless a retryAfter or an auth block holds
      // the server off.
      if (!_authBlocked && !_backedOff() && await _resetPending()) {
        reset = true;
        pull = true;
      }

      final target = _headTarget;
      if (!pull && target > await _safeCursor()) pull = true;
      if (target == _headTarget) _headTarget = -1;

      if (pull && !_stopped) {
        try {
          lastPull = await (reset ? _resetAndPull() : _pull());
          lastPullError = null;
          if (reset) _memReset = false;
        } on Object catch (e) {
          lastPullError = e;
        }
      }
      await _publishStatus();

      // Read the cursor first, then look at the flags in one synchronous section: a
      // request that arrived during the await is seen, and one that arrives after
      // `_running = false` starts a new drain (no lost wake-up).
      final cur = await _safeCursor();
      if (!(_wantFlush || _forcePull || _headTarget > cur)) {
        _running = false;
        return;
      }
    }
    _running = false;
  }

  Future<void> _markResetPending() async {
    _memReset = true;
    try {
      await _markReset?.call();
    } on Object {
      // Kept in memory for this run; the next rejection marks it again.
    }
  }

  Future<bool> _resetPending() async {
    final read = _isResetPending;
    if (read == null) return _memReset;
    try {
      return await read();
    } on Object {
      return false;
    }
  }

  Future<int> _safeCursor() async {
    try {
      return await _cursor();
    } on Object {
      return 0;
    }
  }

  bool _backedOff() {
    final t = _notBefore;
    return t != null && _now().isBefore(t);
  }

  void _afterFlush(SendReport rep) {
    _flushStillWanted = rep.blockedOnPhotos || rep.error != null;
    if (rep.authRequired) {
      _authBlocked = true;
      return;
    }
    final wait = rep.retryAfter;
    if (wait != null) {
      _scheduleRetry(wait);
    } else {
      _notBefore = null;
      _retry?.cancel();
      _retry = null;
    }
  }

  void _scheduleRetry(Duration wait) {
    _notBefore = _now().add(wait);
    _retry?.cancel();
    _retry = Timer(wait, () {
      _retry = null;
      _notBefore = null;
      unawaited(_request(flush: true));
    });
  }

  SyncStatus _withPull(SyncStatus st) =>
      lastPullError == null ? st : st.withPullError('$lastPullError');

  Future<void> _publishStatus() async {
    final read = _readStatus;
    if (read == null || _status.isClosed || !_status.hasListener) return;
    try {
      final st = await read();
      if (_status.isClosed) return;
      _status.add(_withPull(st));
    } on Object {
      // The database may be closing (logout); the next cycle publishes again.
    }
  }
}
