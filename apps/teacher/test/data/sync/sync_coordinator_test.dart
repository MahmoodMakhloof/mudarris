import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/data/sync/feed_applier.dart';
import 'package:mudarris_teacher/data/sync/sync_coordinator.dart';
import 'package:mudarris_teacher/data/sync/sync_engine.dart';

import 'feed_applier_test.dart' show feedSpecs;
import 'harness.dart';

class FakeSocket implements SyncSocketPort {
  final headsCtl = StreamController<int>.broadcast();
  final endedCtl = StreamController<void>.broadcast();
  int starts = 0;
  int stops = 0;
  bool running = false;
  Object? startError;
  bool disposed = false;

  @override
  Stream<int> get heads => headsCtl.stream;
  @override
  Stream<void> get ended => endedCtl.stream;
  @override
  Future<void> start() async {
    starts++;
    if (startError != null) throw startError!;
    running = true;
  }

  @override
  Future<void> stop() async {
    stops++;
    await Future<void>.delayed(const Duration(milliseconds: 5));
    running = false;
  }

  @override
  Future<void> dispose() async => disposed = true;
}

/// A coordinator over scripted flush / pull functions.
class Rig {
  Rig({this.cursor = 10, Duration poll = const Duration(minutes: 5)}) {
    coordinator = SyncCoordinator(
      flush: () async {
        flushes++;
        await flushGate?.future;
        return nextFlush ?? SendReport();
      },
      pull: () async {
        pulls++;
        await pullGate?.future;
        cursor = pullTo ?? cursor;
        return PullReport();
      },
      resetAndPull: () async {
        resets++;
        cursor = pullTo ?? cursor;
        return PullReport()..reset = true;
      },
      cursor: () async {
        await cursorGate?.future;
        return cursor;
      },
      socket: socket,
      sendable: sendable.stream,
      flushDebounce: const Duration(milliseconds: 80),
      pollInterval: poll,
    );
  }

  final sendable = StreamController<void>.broadcast(sync: true);

  final socket = FakeSocket();
  late final SyncCoordinator coordinator;
  int cursor;
  int? pullTo;
  int flushes = 0;
  int pulls = 0;
  int resets = 0;
  SendReport? nextFlush;
  Completer<void>? flushGate;
  Completer<void>? pullGate;
  Completer<void>? cursorGate;
}

Future<void> settle([int ms = 30]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  group('flush after local writes (A-C1)', () {
    test(
      'one enqueue while online flushes exactly once after the debounce',
      () async {
        final r = Rig();
        await r.coordinator.start();
        await settle();
        final base = r.flushes;
        r.sendable.add(null);
        await settle(30);
        expect(r.flushes, base, reason: 'not before the debounce');
        await settle(150);
        expect(r.flushes, base + 1);
        await r.coordinator.dispose();
      },
    );

    test('a burst of 10 enqueues gives one flush', () async {
      final r = Rig();
      await r.coordinator.start();
      await settle();
      final base = r.flushes;
      for (var i = 0; i < 10; i++) {
        r.sendable.add(null);
        await settle(5);
      }
      await settle(250);
      expect(r.flushes, base + 1);
      await r.coordinator.dispose();
    });

    test('an enqueue while stopped (or before ready) does nothing', () async {
      final r = Rig();
      r.sendable.add(null);
      await settle(150);
      expect(r.flushes, 0);
      await r.coordinator.start();
      await settle();
      final base = r.flushes;
      r.sendable.add(null);
      await r.coordinator.stop();
      await settle(200);
      expect(r.flushes, base);
      r.sendable.add(null);
      await settle(200);
      expect(r.flushes, base);
      await r.coordinator.dispose();
    });

    test('retryAfter is honoured: no flush before it elapses', () async {
      final r = Rig();
      r.nextFlush = SendReport()
        ..error = 'busy'
        ..retryAfter = const Duration(milliseconds: 600);
      await r.coordinator.start();
      await settle();
      final base = r.flushes;
      r.nextFlush = null;
      r.sendable.add(null);
      await settle(200);
      expect(r.flushes, base, reason: 'backed off');
      await settle(600);
      expect(r.flushes, base + 1, reason: 'the retry timer flushes');
      await r.coordinator.dispose();
    });
  });

  test(
    'socket head 12 with cursor 10 triggers exactly one pull, even for 3 frames within 100 ms',
    () async {
      final r = Rig();
      await r.coordinator.start();
      await settle();
      r.pullTo = 12;
      final base = r.pulls;
      r.pullGate = Completer<void>();
      r.socket.headsCtl.add(12);
      await settle(5);
      r.socket.headsCtl.add(12);
      await settle(5);
      r.socket.headsCtl.add(12);
      await settle(20);
      r.pullGate!.complete();
      r.pullGate = null;
      await settle(50);
      expect(r.pulls - base, 1);
      await r.coordinator.dispose();
    },
  );

  test('a head not greater than the cursor does nothing', () async {
    final r = Rig();
    await r.coordinator.start();
    await settle();
    final base = r.pulls;
    r.socket.headsCtl.add(10);
    r.socket.headsCtl.add(9);
    await settle();
    expect(r.pulls, base);
    await r.coordinator.dispose();
  });

  test('head -1 is an unconditional pull, whatever the cursor', () async {
    final r = Rig(cursor: 500);
    await r.coordinator.start();
    await settle();
    final base = r.pulls;
    r.socket.headsCtl.add(-1);
    await settle();
    expect(r.pulls, base + 1);
    await r.coordinator.dispose();
  });

  test(
    'start() starts the socket on every ready transition; stop stops it; dispose disposes it',
    () async {
      final r = Rig();
      final ready = StreamController<bool>();
      r.coordinator.bindReady(ready.stream);
      ready.add(true);
      await settle();
      expect(r.socket.starts, 1);
      ready.add(false);
      await settle();
      expect(r.socket.stops, 1);
      ready.add(true);
      await settle();
      expect(r.socket.starts, 2);
      // A second `ready` without a stop still calls start (the socket ignores it if running).
      await r.coordinator.start();
      expect(r.socket.starts, 3);
      await r.coordinator.dispose();
      expect(r.socket.disposed, isTrue);
      await ready.close();
    },
  );

  test('an ended socket is noted and restarted by the next start()', () async {
    final r = Rig();
    await r.coordinator.start();
    r.socket.endedCtl.add(null);
    await settle();
    expect(r.coordinator.socketEnded, isTrue);
    await r.coordinator.start();
    expect(r.coordinator.socketEnded, isFalse);
    expect(r.socket.starts, 2);
    await r.coordinator.dispose();
  });

  test(
    'the poll timer and app resume trigger a pull; pause stops the timer',
    () async {
      final r = Rig(poll: const Duration(milliseconds: 60));
      await r.coordinator.start();
      await settle();
      final base = r.pulls;
      await settle(150);
      expect(r.pulls, greaterThanOrEqualTo(base + 2));
      r.coordinator.onPaused();
      await settle(20);
      final paused = r.pulls;
      await settle(150);
      expect(r.pulls, paused);
      await r.coordinator.onResumed();
      expect(r.pulls, paused + 1);
      await r.coordinator.dispose();
    },
  );

  test(
    'every flush is followed by a pull; triggers during a run coalesce into one follow-up',
    () async {
      final r = Rig();
      await r.coordinator.start();
      await settle();
      final f = r.flushes;
      final p = r.pulls;
      r.flushGate = Completer<void>();
      final a = r.coordinator.syncNow();
      final b = r.coordinator.syncNow();
      final c = r.coordinator.syncNow();
      await settle();
      expect(r.flushes - f, 1, reason: 'only one flush at a time');
      r.flushGate!.complete();
      r.flushGate = null;
      await Future.wait([a, b, c]);
      expect(r.flushes - f, 2, reason: 'one coalesced follow-up');
      expect(r.pulls - p, 2);
      await r.coordinator.dispose();
    },
  );

  test('never a flush and a pull at the same time', () async {
    final r = Rig();
    var active = 0;
    var overlap = false;
    final c = SyncCoordinator(
      flush: () async {
        if (++active > 1) overlap = true;
        await settle(10);
        active--;
        return SendReport();
      },
      pull: () async {
        if (++active > 1) overlap = true;
        await settle(10);
        active--;
        return PullReport();
      },
      resetAndPull: () async => PullReport(),
      cursor: () async => 0,
    );
    await c.start();
    unawaited(c.syncNow());
    unawaited(c.onResumed());
    await c.syncNow();
    expect(overlap, isFalse);
    await c.dispose();
    expect(r.flushes, 0);
  });

  test(
    'SendReport.retryAfter: no flush before it elapses; triggers coalesce; then it flushes again',
    () async {
      final r = Rig();
      r.nextFlush = SendReport()
        ..error = 'timeout'
        ..retryAfter = const Duration(milliseconds: 200);
      await r.coordinator.start();
      await settle();
      expect(r.flushes, 1);
      r.nextFlush = SendReport();
      await r.coordinator.syncNow();
      await r.coordinator.syncNow();
      expect(r.flushes, 1, reason: 'still inside retryAfter');
      await settle(260);
      expect(r.flushes, 2, reason: 'the retry timer flushes once it elapsed');
      await r.coordinator.dispose();
    },
  );

  test(
    'a flush with rejected/expired/quarantined runs resetAndPull instead of a plain pull',
    () async {
      for (final rep in [
        SendReport()..rejected = 1,
        SendReport()..expired = 1,
        SendReport()..quarantined = 1,
      ]) {
        final r = Rig();
        r.nextFlush = rep;
        await r.coordinator.start();
        await settle();
        expect(r.resets, 1);
        await r.coordinator.dispose();
      }
    },
  );

  test(
    'authRequired stops flushing and pulling until the next start()',
    () async {
      final r = Rig();
      r.nextFlush = SendReport()
        ..authRequired = true
        ..error = 'unauthorized';
      await r.coordinator.start();
      await settle();
      final f = r.flushes;
      await r.coordinator.syncNow();
      expect(r.flushes, f);
      r.nextFlush = SendReport();
      await r.coordinator.start();
      await settle();
      expect(r.flushes, f + 1);
      await r.coordinator.dispose();
    },
  );

  test('a pull error is kept and does not stop the loop', () async {
    var n = 0;
    final c = SyncCoordinator(
      flush: () async => SendReport(),
      pull: () async {
        if (n++ == 0) throw NetworkException('offline');
        return PullReport();
      },
      resetAndPull: () async => PullReport(),
      cursor: () async => 0,
    );
    await c.start();
    expect(c.lastPullError, isNotNull);
    await c.syncNow();
    expect(c.lastPullError, isNull);
    await c.dispose();
  });

  test(
    'fix1: a syncNow arriving during the final cursor read is not lost; its future completes after its work',
    () async {
      final r = Rig();
      await r.coordinator.start();
      await settle();
      final f = r.flushes;
      r.cursorGate = Completer<void>();
      final first = r.coordinator.syncNow();
      await settle(20);
      expect(r.flushes - f, 1);
      var secondDone = false;
      final second = r.coordinator.syncNow().then((_) => secondDone = true);
      await settle(20);
      expect(secondDone, isFalse);
      r.cursorGate!.complete();
      r.cursorGate = null;
      await Future.wait([first, second]);
      expect(r.flushes - f, 2);
      await r.coordinator.dispose();
    },
  );

  test(
    'fix1: a resume or -1 head during the cursor read still pulls',
    () async {
      final r = Rig();
      await r.coordinator.start();
      await settle();
      final p = r.pulls;
      r.cursorGate = Completer<void>();
      final first = r.coordinator.onResumed();
      await settle(20);
      r.socket.headsCtl.add(-1);
      await settle(20);
      r.cursorGate!.complete();
      r.cursorGate = null;
      await first;
      await settle(20);
      expect(r.pulls - p, 2);
      await r.coordinator.dispose();
    },
  );

  test(
    'fix3: ready true, false, true in a burst leaves one live socket and one listener',
    () async {
      final r = Rig();
      final ready = StreamController<bool>();
      r.coordinator.bindReady(ready.stream);
      ready
        ..add(true)
        ..add(false)
        ..add(true);
      await settle(150);
      expect(r.socket.running, isTrue);
      expect(r.socket.headsCtl.hasListener, isTrue);
      final p = r.pulls;
      r.pullTo = 99;
      r.socket.headsCtl.add(50);
      await settle(40);
      expect(r.pulls - p, 1, reason: 'one listener, not two');
      await r.coordinator.dispose();
      await ready.close();
    },
  );

  test(
    'fix4: a socket start failure is caught and surfaced, not unhandled',
    () async {
      final r = Rig();
      r.socket.startError = StateError('boom');
      await r.coordinator.start();
      await settle();
      expect(r.coordinator.lastSocketError, isNotNull);
      await r.coordinator.dispose();
    },
  );

  test('fix5: lastPullError is surfaced in SyncStatus', () async {
    const base = SyncStatus(
      pending: 0,
      sending: false,
      lastError: null,
      rejectedUnacknowledged: 0,
    );
    final c = SyncCoordinator(
      flush: () async => SendReport(),
      pull: () async => throw NetworkException('offline'),
      resetAndPull: () async => PullReport(),
      cursor: () async => 0,
      readStatus: () async => base,
    );
    final seen = <SyncStatus>[];
    final sub = c.status.listen(seen.add);
    await c.start();
    await settle();
    await sub.cancel();
    expect(seen.last.pullError, isNotNull);
    await c.dispose();
  });

  group('with the real engine and applier', () {
    late Harness h;
    late FeedApplier applier;
    late SyncCoordinator coordinator;

    setUp(() async {
      h = await Harness.create(specs: feedSpecs());
      applier = FeedApplier(db: h.db, api: h.api, outbox: h.outbox);
      coordinator = SyncCoordinator.forSession(
        engine: h.engine,
        applier: applier,
        pollInterval: const Duration(minutes: 5),
        flushDebounce: const Duration(milliseconds: 60),
      );
    });
    tearDown(() async {
      await coordinator.dispose();
      await h.db.close();
    });

    test(
      'A-C1: Outbox.enqueue alone makes the coordinator send the row',
      () async {
        await coordinator.start();
        await settle(100);
        await h.outbox.enqueue('student.create', {
          'id': newId(),
          'cardCode': 'ABCDEFGH',
          'name': 'جديد',
        });
        await settle(500);
        expect(await h.outbox.count(), 0);
      },
    );

    test(
      'flush then pull: the queued create is sent and the row ends not pending',
      () async {
        final sid = newId();
        await h.outbox.enqueue('student.create', {
          'id': sid,
          'cardCode': 'ABCDEFGH',
          'name': 'جديد',
        });
        await coordinator.start();
        await coordinator.syncNow();
        expect(await h.outbox.count(), 0);
        final rows = await h.db.query('students');
        expect(rows.single['pending'], 0);
      },
    );

    test(
      'P3-7: a rejected command leaves no phantom row (reset and re-pull)',
      () async {
        // The server knows no such student: student.patch is rejected not_found.
        final ghost = newId();
        await h.db.insert('students', {
          'id': ghost,
          'data': '{"name":"x"}',
          'pending': 0,
        });
        await h.outbox.enqueue('student.patch', {
          'id': ghost,
          'fields': {'name': 'y'},
        });
        expect((await h.db.query('students')).single['pending'], 1);
        await coordinator.start();
        await coordinator.syncNow();
        expect(await h.outbox.count(), 0);
        expect(await h.db.query('students'), isEmpty);
        expect(
          (await h.db.query(LocalTables.commandLog)).single['status'],
          'rejected',
        );
      },
    );

    test('a ChangeOp.unknown page shows up in the status stream', () async {
      // Covered at the applier level; here the status reader reflects the flag.
      await h.db.insert(LocalTables.syncState, {
        'key': SyncStateKeys.updateRequired,
        'value': '1',
      });
      final seen = <SyncStatus>[];
      final sub = coordinator.status.listen(seen.add);
      await coordinator.start();
      await coordinator.syncNow();
      await settle();
      await sub.cancel();
      expect(seen.any((s) => s.updateRequired), isTrue);
    });
  });
}
