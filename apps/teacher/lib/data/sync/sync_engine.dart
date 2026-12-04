import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../db/tables.dart';
import 'outbox.dart';
import 'photo_upload_queue.dart';

/// Commands per batch.
const kMaxBatchCommands = 100;

/// A batch body stays under this (the server limit is 512 KB).
const kMaxBatchBytes = 450000;

/// After this many answers with a status this build does not recognise, the command
/// is quarantined and surfaced instead of being resent forever.
const kMaxUnrecognizedAttempts = 3;

/// After this many consecutive identical permanent 4xx answers the engine reports
/// [SyncStatus.blockedPermanent] (it keeps backing off and never drops anything).
const kBlockedAfter = 5;

/// A photo-dependent command still waiting for its photos after this many flushes is
/// reported in [SyncStatus.stuckPhotos] (it is kept, never deleted).
const kStuckPhotoAttempts = 10;

/// Cap of the 2^n second backoff.
const kMaxBackoff = Duration(seconds: 300);

/// What the sync status page and banner show.
class SyncStatus {
  const SyncStatus({
    required this.pending,
    required this.sending,
    required this.lastError,
    required this.rejectedUnacknowledged,
    this.quarantined = 0,
    this.quarantinedByType = const {},
    this.blockedPermanent = false,
    this.blockedCode,
    this.stuckPhotos = 0,
    this.updateRequired = false,
    this.pullError,
  });

  /// Commands still in the outbox (quarantined ones included).
  final int pending;
  final bool sending;
  final String? lastError;

  /// Rejected commands the user has not seen yet.
  final int rejectedUnacknowledged;

  /// Commands parked in quarantine: they need attention, they are not sent.
  final int quarantined;

  /// [quarantined] grouped by command type, so a quarantined `payment.record` shows.
  final Map<String, int> quarantinedByType;

  /// [kBlockedAfter] consecutive identical permanent 4xx answers (403, 404, 409, 422...).
  /// Nothing is dropped; cleared by the next successful batch.
  final bool blockedPermanent;

  /// The HTTP status behind [blockedPermanent].
  final int? blockedCode;

  /// Photo-dependent commands waiting for their photos for [kStuckPhotoAttempts]
  /// flushes or more. Kept, never deleted.
  final int stuckPhotos;

  /// A feed page held an op this build cannot read; the pull is held at its cursor
  /// until the app is updated ("update the app" state).
  final bool updateRequired;

  /// The last feed pull failed with this message (null when it worked).
  final String? pullError;

  /// This status with [pullError] set.
  SyncStatus withPullError(String? error) => SyncStatus(
    pending: pending,
    sending: sending,
    lastError: lastError,
    rejectedUnacknowledged: rejectedUnacknowledged,
    quarantined: quarantined,
    quarantinedByType: quarantinedByType,
    blockedPermanent: blockedPermanent,
    blockedCode: blockedCode,
    stuckPhotos: stuckPhotos,
    updateRequired: updateRequired,
    pullError: error,
  );

  @override
  bool operator ==(Object other) =>
      other is SyncStatus &&
      other.pending == pending &&
      other.sending == sending &&
      other.lastError == lastError &&
      other.rejectedUnacknowledged == rejectedUnacknowledged &&
      other.quarantined == quarantined &&
      other.blockedPermanent == blockedPermanent &&
      other.blockedCode == blockedCode &&
      other.stuckPhotos == stuckPhotos &&
      other.updateRequired == updateRequired &&
      other.pullError == pullError &&
      other.quarantinedByType.length == quarantinedByType.length &&
      other.quarantinedByType.entries.every(
        (e) => quarantinedByType[e.key] == e.value,
      );

  @override
  int get hashCode => Object.hash(
    pending,
    sending,
    lastError,
    rejectedUnacknowledged,
    quarantined,
    blockedPermanent,
    blockedCode,
    stuckPhotos,
    updateRequired,
    pullError,
  );

  @override
  String toString() =>
      'SyncStatus(pending: $pending, sending: $sending, lastError: $lastError, '
      'rejectedUnacknowledged: $rejectedUnacknowledged, quarantined: $quarantined '
      '$quarantinedByType, blockedPermanent: $blockedPermanent, '
      'stuckPhotos: $stuckPhotos, updateRequired: $updateRequired, pullError: $pullError)';
}

/// The outcome of one [SyncEngine.flush].
class SendReport {
  int applied = 0;
  int rejected = 0;
  int quarantined = 0;
  int expired = 0;

  /// Commands the server answered `retry` (or an unrecognised status) this flush.
  int retried = 0;

  /// The send stopped on a command whose photos are not uploaded yet.
  bool blockedOnPhotos = false;

  /// A `401` survived the client's refresh: wait for a new login.
  bool authRequired = false;

  /// Why the send stopped early, when it did.
  String? error;

  /// When to call [SyncEngine.flush] again after a stop that is worth retrying.
  Duration? retryAfter;

  /// A rejected, expired or quarantined command left a phantom local projection:
  /// the coordinator runs `FeedApplier.resetAndPull()` (ledger P3-7).
  bool get needsReset => rejected + expired + quarantined > 0;
}

/// Sends the outbox to `POST /sync/commands` in ordered batches (docs/SYNC_PROTOCOL.md
/// "Client outbox rules"). Transport failures never drop a command and never log out.
class SyncEngine {
  SyncEngine({
    required Outbox outbox,
    required Database db,
    required SyncApi api,
    PhotoUploadQueue? photos,
  }) : _outbox = outbox,
       _db = db,
       _api = api,
       _photos = photos {
    _outbox.onChanged = _statusSoon;
    _outbox.onSendable = () {
      if (!_sendable.isClosed) _sendable.add(null);
    };
  }

  final Outbox _outbox;
  final Database _db;
  final SyncApi _api;
  final PhotoUploadQueue? _photos;

  final _status = StreamController<SyncStatus>.broadcast();
  Stream<SyncStatus> get status => _status.stream;

  final _sendable = StreamController<void>.broadcast(sync: true);

  /// Fires when the outbox gained a sendable row (the coordinator flushes on it).
  Stream<void> get sendable => _sendable.stream;

  Future<SendReport>? _inflight;
  bool _sending = false;
  String? _lastError;
  int _failures = 0;
  int? _permCode;
  int _permCount = 0;
  bool _blocked = false;

  /// Sends everything sendable. Concurrent calls share one run.
  Future<SendReport> flush() => _inflight ??= _runAgain().whenComplete(() {
    _inflight = null;
  });

  /// Runs, then runs again while commands enqueued during the run are still sendable
  /// (a clean run empties the queue, so this ends; a stop or a photo hold ends it too).
  Future<SendReport> _runAgain() async {
    final report = SendReport();
    while (true) {
      await _run(report);
      if (report.error != null ||
          report.authRequired ||
          report.blockedOnPhotos) {
        return report;
      }
      if ((await _outbox.sendable(limit: 1)).isEmpty) return report;
    }
  }

  Future<SyncStatus> currentStatus() async {
    final byType = <String, int>{};
    for (final r in await _db.rawQuery(
      'SELECT type, count(*) AS n FROM ${LocalTables.outbox} '
      'WHERE quarantined = 1 GROUP BY type',
    )) {
      byType[r['type']! as String] = r['n']! as int;
    }
    final stuck =
        Sqflite.firstIntValue(
          await _db.rawQuery(
            'SELECT count(*) FROM ${LocalTables.outbox} o JOIN '
            '${LocalTables.localPrefs} p ON p.key = '
            "'$kPhotoGatePrefix' || o.command_id "
            'WHERE o.quarantined = 0 AND CAST(p.value AS INTEGER) >= ?',
            [kStuckPhotoAttempts],
          ),
        ) ??
        0;
    return SyncStatus(
      pending: await _outbox.count(),
      sending: _sending,
      lastError: _lastError,
      rejectedUnacknowledged:
          Sqflite.firstIntValue(
            await _db.rawQuery(
              'SELECT count(*) FROM ${LocalTables.commandLog} '
              "WHERE status = 'rejected' AND acknowledged = 0",
            ),
          ) ??
          0,
      quarantined: byType.values.fold<int>(0, (a, b) => a + b),
      quarantinedByType: byType,
      blockedPermanent: _blocked,
      blockedCode: _blocked ? _permCode : null,
      stuckPhotos: stuck,
      updateRequired: (await _db.query(
        LocalTables.syncState,
        where: 'key = ?',
        whereArgs: [SyncStateKeys.updateRequired],
      )).isNotEmpty,
    );
  }

  Future<void> refreshStatus() async {
    if (_status.isClosed || !_status.hasListener) return;
    _status.add(await currentStatus());
  }

  // The outbox changed: refresh for listeners; a closed database is not an error here.
  void _statusSoon() => unawaited(refreshStatus().catchError((Object _) {}));

  /// Marks every rejected command as seen.
  Future<void> acknowledgeRejected() async {
    await _db.update(LocalTables.commandLog, {
      'acknowledged': 1,
    }, where: "status = 'rejected' AND acknowledged = 0");
    await refreshStatus();
  }

  Future<void> dispose() async {
    await _sendable.close();
    await _status.close();
  }

  Future<SendReport> _run(SendReport report) async {
    _sending = true;
    try {
      await refreshStatus();
      report.expired += await _outbox.expireStale();
      try {
        await _photos?.drain();
      } on Object {
        // Photos stay queued; their commands are held back below.
      }
      // Commands held back for their photos during this run (they stay queued).
      final held = <int>{};
      while (true) {
        final entries = await _outbox.sendable(
          limit: kMaxBatchCommands,
          excludeSeqs: held,
        );
        if (entries.isEmpty) break;
        final batch = _cut(entries);
        final ready = <OutboxEntry>[];
        for (final e in batch) {
          if (await _waitingForPhotos(e)) {
            held.add(e.seq);
            await _countPhotoWait(e);
          } else {
            ready.add(e);
            if (_photoIds(e).isNotEmpty) await clearPhotoGate(_db, e.commandId);
          }
        }
        if (ready.isEmpty) continue;
        if (!await _send(ready, report)) break;
      }
      report.blockedOnPhotos = held.isNotEmpty;
    } finally {
      _sending = false;
      await refreshStatus();
    }
    return report;
  }

  /// A command waits only when it names photos that are not uploaded. Every other
  /// command, `payment.record` first of all, passes the gate (P3-PHOTO).
  Future<bool> _waitingForPhotos(OutboxEntry e) async {
    final photos = _photos;
    if (photos == null || e.type == kNeverExpireType) return false;
    for (final id in _photoIds(e)) {
      if (!await photos.isUploaded(id)) return true;
    }
    return false;
  }

  Future<void> _countPhotoWait(OutboxEntry e) async {
    final key = '$kPhotoGatePrefix${e.commandId}';
    final rows = await _db.query(
      LocalTables.localPrefs,
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
    );
    final n = rows.isEmpty
        ? 0
        : int.tryParse((rows.first['value'] as String?) ?? '') ?? 0;
    await _db.insert(LocalTables.localPrefs, {
      'key': key,
      'value': '${n + 1}',
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// The longest prefix of [entries] whose JSON body fits [kMaxBatchBytes].
  List<OutboxEntry> _cut(List<OutboxEntry> entries) {
    var size = 16;
    final out = <OutboxEntry>[];
    for (final e in entries) {
      final n = utf8.encode(jsonEncode(e.toCommand().toJson())).length + 1;
      if (out.isNotEmpty && size + n > kMaxBatchBytes) break;
      out.add(e);
      size += n;
    }
    return out;
  }

  List<String> _photoIds(OutboxEntry e) {
    try {
      final v = e.payloadMap['photoIds'];
      return v is List ? [for (final x in v) x.toString()] : const [];
    } on Object {
      return const [];
    }
  }

  /// Sends [batch] (stored order). Returns false when the flush must stop here.
  Future<bool> _send(List<OutboxEntry> batch, SendReport report) async {
    final nowMs = _outbox.now().millisecondsSinceEpoch;
    final ph = List.filled(batch.length, '?').join(',');
    final ids = [for (final e in batch) e.commandId];
    await _db.rawUpdate(
      'UPDATE ${LocalTables.outbox} SET sent_at = COALESCE(sent_at, ?), '
      'last_attempt_at = ? WHERE command_id IN ($ph)',
      [nowMs, nowMs, ...ids],
    );
    CommandBatchResult res;
    try {
      res = await _api.postCommands([for (final e in batch) e.toCommand()]);
    } on ApiException catch (e) {
      switch (e.status) {
        case 401:
          report.authRequired = true;
          report.error = 'unauthorized';
          _lastError = 'unauthorized';
          return false;
        case 413:
          if (batch.length > 1) {
            final half = batch.length ~/ 2;
            if (!await _send(batch.sublist(0, half), report)) return false;
            return _send(batch.sublist(half), report);
          }
          await _quarantine(batch, 'payload_too_large', e.message, report);
          return true;
        case 400:
          // One bad command must not park the rest (P3-QUAR): bisect like a 413 and
          // quarantine only a single command that still gets 400 on its own.
          if (batch.length > 1) {
            final half = batch.length ~/ 2;
            if (!await _send(batch.sublist(0, half), report)) return false;
            return _send(batch.sublist(half), report);
          }
          await _quarantine(batch, e.code, e.message, report);
          return true;
        default:
          if (e.status == 429 || e.status >= 500) {
            return _transportFailure('${e.status} ${e.code}', report);
          }
          // 403, 404, 409, 422...: never dropped, keep backing off; after
          // [kBlockedAfter] identical answers the status shows it (P3-BLOCK).
          if (_permCode == e.status) {
            _permCount++;
          } else {
            _permCode = e.status;
            _permCount = 1;
          }
          if (_permCount >= kBlockedAfter) _blocked = true;
          return _transportFailure('${e.status} ${e.code}', report);
      }
    } on NetworkException catch (e) {
      return _transportFailure(e.message, report);
    } on http.ClientException catch (e) {
      return _transportFailure(e.message, report);
    } on TimeoutException {
      return _transportFailure('timeout', report);
    } on ResultMismatchException {
      return _transportFailure('result_mismatch', report);
    } on FormatException catch (e) {
      return _transportFailure('bad response: ${e.message}', report);
    }
    _lastError = null;
    _permCode = null;
    _permCount = 0;
    _blocked = false;
    return _handleResults(batch, res, report);
  }

  Future<bool> _transportFailure(String message, SendReport report) async {
    _failures++;
    _lastError = message;
    report.error = message;
    report.retryAfter = _backoff();
    return false;
  }

  Duration _backoff() {
    final secs = math.pow(2, math.min(_failures, 9)).toInt();
    final d = Duration(seconds: secs);
    return d > kMaxBackoff ? kMaxBackoff : d;
  }

  Future<void> _quarantine(
    List<OutboxEntry> batch,
    String code,
    String message,
    SendReport report,
  ) async {
    final at = _outbox.now().millisecondsSinceEpoch;
    await _db.transaction((tx) async {
      for (final e in batch) {
        await tx.update(
          LocalTables.outbox,
          {'quarantined': 1, 'last_error': '$code: $message'},
          where: 'command_id = ?',
          whereArgs: [e.commandId],
        );
        await _log(tx, e, 'quarantined', code, message, at);
      }
    });
    report.quarantined += batch.length;
  }

  Future<void> _log(
    DatabaseExecutor tx,
    OutboxEntry e,
    String status,
    String? code,
    String? message,
    int at, {
    Map<String, dynamic>? details,
  }) => tx.insert(LocalTables.commandLog, {
    'command_id': e.commandId,
    'type': e.type,
    'payload': e.payload,
    'status': status,
    'code': code,
    'message': message,
    'details': details == null ? null : jsonEncode(details),
    'at': at,
    'acknowledged': 0,
  }, conflictAlgorithm: ConflictAlgorithm.replace);

  Future<void> _clearGate(DatabaseExecutor tx, OutboxEntry e) =>
      clearPhotoGate(tx, e.commandId);

  Future<bool> _handleResults(
    List<OutboxEntry> batch,
    CommandBatchResult res,
    SendReport report,
  ) async {
    final at = _outbox.now().millisecondsSinceEpoch;
    var stopped = false;
    await _db.transaction((tx) async {
      for (var i = 0; i < batch.length; i++) {
        final e = batch[i];
        final r = res.results[i];
        if (!r.statusRecognized) {
          final attempts = e.attempts + 1;
          final raw = r.rawStatus ?? 'missing';
          report.retried++;
          if (attempts >= kMaxUnrecognizedAttempts) {
            await tx.update(
              LocalTables.outbox,
              {
                'attempts': attempts,
                'raw_status': raw,
                'last_attempt_at': at,
                'quarantined': 1,
                'last_error': 'unrecognized status: $raw',
              },
              where: 'command_id = ?',
              whereArgs: [e.commandId],
            );
            await _log(
              tx,
              e,
              'quarantined',
              'unrecognized_status',
              'status: $raw',
              at,
            );
            report.quarantined++;
            _lastError = 'unrecognized status: $raw';
            // Later results are retry by contract; the next loop resends them.
          } else {
            await tx.update(
              LocalTables.outbox,
              {
                'attempts': attempts,
                'raw_status': raw,
                'last_attempt_at': at,
                'last_error': 'unrecognized status: $raw',
              },
              where: 'command_id = ?',
              whereArgs: [e.commandId],
            );
            stopped = true;
          }
          break;
        }
        switch (r.status) {
          case CommandStatus.applied:
            final spec = _outbox.specs[e.type];
            await spec?.onResult?.call(tx, e.payloadMap, r);
            await _log(tx, e, 'applied', null, null, at);
            await tx.insert(
              LocalTables.ackedCommands,
              {
                'command_id': e.commandId,
                'type': e.type,
                'ack_seq': res.seq,
                'acked_at': at,
              },
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
            await tx.delete(
              LocalTables.outbox,
              where: 'command_id = ?',
              whereArgs: [e.commandId],
            );
            await _clearGate(tx, e);
            report.applied++;
          case CommandStatus.rejected:
            await _log(
              tx,
              e,
              'rejected',
              r.code,
              r.message,
              at,
              details: r.details,
            );
            await tx.delete(
              LocalTables.outbox,
              where: 'command_id = ?',
              whereArgs: [e.commandId],
            );
            await _clearGate(tx, e);
            report.rejected++;
          case CommandStatus.retry:
            await tx.update(
              LocalTables.outbox,
              {
                'attempts': e.attempts + 1,
                'raw_status': 'retry',
                'last_attempt_at': at,
                'last_error': r.message ?? r.code ?? 'retry',
              },
              where: 'command_id = ?',
              whereArgs: [e.commandId],
            );
            report.retried++;
            stopped = true;
        }
        if (stopped) break;
      }
    });
    if (stopped) {
      _failures++;
      report.retryAfter = _backoff();
      report.error = 'retry';
      return false;
    }
    _failures = 0;
    return true;
  }
}
