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
  });

  /// Commands still in the outbox (quarantined ones included).
  final int pending;
  final bool sending;
  final String? lastError;

  /// Rejected commands the user has not seen yet.
  final int rejectedUnacknowledged;

  /// Commands parked in quarantine: they need attention, they are not sent.
  final int quarantined;

  @override
  bool operator ==(Object other) =>
      other is SyncStatus &&
      other.pending == pending &&
      other.sending == sending &&
      other.lastError == lastError &&
      other.rejectedUnacknowledged == rejectedUnacknowledged &&
      other.quarantined == quarantined;

  @override
  int get hashCode => Object.hash(
    pending,
    sending,
    lastError,
    rejectedUnacknowledged,
    quarantined,
  );

  @override
  String toString() =>
      'SyncStatus(pending: $pending, sending: $sending, lastError: $lastError, '
      'rejectedUnacknowledged: $rejectedUnacknowledged, quarantined: $quarantined)';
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
  }

  final Outbox _outbox;
  final Database _db;
  final SyncApi _api;
  final PhotoUploadQueue? _photos;

  final _status = StreamController<SyncStatus>.broadcast();
  Stream<SyncStatus> get status => _status.stream;

  Future<SendReport>? _inflight;
  bool _sending = false;
  String? _lastError;
  int _failures = 0;

  /// Sends everything sendable. Concurrent calls share one run.
  Future<SendReport> flush() => _inflight ??= _run().whenComplete(() {
    _inflight = null;
  });

  Future<SyncStatus> currentStatus() async => SyncStatus(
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
    quarantined:
        Sqflite.firstIntValue(
          await _db.rawQuery(
            'SELECT count(*) FROM ${LocalTables.outbox} WHERE quarantined = 1',
          ),
        ) ??
        0,
  );

  Future<void> refreshStatus() async {
    if (_status.isClosed || !_status.hasListener) return;
    _status.add(await currentStatus());
  }

  // The outbox changed: refresh for listeners; a closed database is not an error here.
  void _statusSoon() => unawaited(refreshStatus().catchError((Object _) {}));

  /// Marks every rejected command as seen.
  Future<void> acknowledgeRejected() async {
    await _db.update(
      LocalTables.commandLog,
      {'acknowledged': 1},
      where: "status = 'rejected' AND acknowledged = 0",
    );
    await refreshStatus();
  }

  Future<void> dispose() => _status.close();

  Future<SendReport> _run() async {
    final report = SendReport();
    _sending = true;
    try {
      await refreshStatus();
      report.expired = await _outbox.expireStale();
      try {
        await _photos?.drain();
      } on Object {
        // Photos stay queued; the gate below holds their commands back.
      }
      while (true) {
        final entries = await _outbox.sendable(limit: kMaxBatchCommands);
        if (entries.isEmpty) break;
        final batch = _cut(entries);
        final allowed = await _photoReady(batch);
        if (allowed.isEmpty) {
          report.blockedOnPhotos = true;
          break;
        }
        if (!await _send(allowed, report)) break;
        if (allowed.length < batch.length) {
          report.blockedOnPhotos = true;
          break;
        }
      }
    } finally {
      _sending = false;
      await refreshStatus();
    }
    return report;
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

  /// The prefix before the first command naming a photo that is not uploaded.
  Future<List<OutboxEntry>> _photoReady(List<OutboxEntry> batch) async {
    final photos = _photos;
    if (photos == null) return batch;
    final out = <OutboxEntry>[];
    for (final e in batch) {
      final ids = _photoIds(e);
      var ready = true;
      for (final id in ids) {
        if (!await photos.isUploaded(id)) {
          ready = false;
          break;
        }
      }
      if (!ready) break;
      out.add(e);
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
          await _quarantine(batch, e.code, e.message, report);
          return true;
        default:
          // 429, 5xx and anything unexpected: transient, resend the same batch.
          return _transportFailure('${e.status} ${e.code}', report);
      }
    } on NetworkException catch (e) {
      return _transportFailure(e.message, report);
    } on http.ClientException catch (e) {
      return _transportFailure(e.message, report);
    } on TimeoutException {
      return _transportFailure('timeout', report);
    } on FormatException catch (e) {
      return _transportFailure('bad response: ${e.message}', report);
    }
    _lastError = null;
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
    int at,
  ) => tx.insert(LocalTables.commandLog, {
    'command_id': e.commandId,
    'type': e.type,
    'payload': e.payload,
    'status': status,
    'code': code,
    'message': message,
    'at': at,
    'acknowledged': 0,
  }, conflictAlgorithm: ConflictAlgorithm.replace);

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
            await tx.insert(LocalTables.ackedCommands, {
              'command_id': e.commandId,
              'type': e.type,
              'ack_seq': res.seq,
              'acked_at': at,
            }, conflictAlgorithm: ConflictAlgorithm.replace);
            await tx.delete(
              LocalTables.outbox,
              where: 'command_id = ?',
              whereArgs: [e.commandId],
            );
            report.applied++;
          case CommandStatus.rejected:
            await _log(tx, e, 'rejected', r.code, r.message, at);
            await tx.delete(
              LocalTables.outbox,
              where: 'command_id = ?',
              whereArgs: [e.commandId],
            );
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
