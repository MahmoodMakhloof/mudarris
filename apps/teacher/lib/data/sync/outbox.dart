import 'dart:convert';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../db/tables.dart';
import '../session/session_outbox.dart';
import 'command_specs.dart';

/// Unsent commands older than this are expired, `payment.record` excepted (P3-5).
const kCommandExpiry = Duration(days: 90);

/// The one command type that is never expired and never dropped locally (P3-5).
const kNeverExpireType = 'payment.record';

/// `local_prefs` key prefix of the per-command photo-wait counter.
const kPhotoGatePrefix = 'photo_gate:';

/// Removes the photo-wait counter of [commandId] (photos ready, released, expired,
/// dropped or superseded).
Future<void> clearPhotoGate(DatabaseExecutor ex, String commandId) => ex.delete(
  LocalTables.localPrefs,
  where: 'key = ?',
  whereArgs: ['$kPhotoGatePrefix$commandId'],
);

/// One outbox row. Implements the session layer's [PendingCommand] (payload is the
/// stored JSON text).
class OutboxEntry extends PendingCommand {
  const OutboxEntry({
    required super.commandId,
    required super.type,
    required super.payload,
    required this.seq,
    required this.clientTs,
    required this.createdAt,
    required this.sentAt,
    required this.attempts,
    required this.quarantined,
    required this.rawStatus,
    required this.lastError,
  });

  factory OutboxEntry.fromRow(Map<String, Object?> r) => OutboxEntry(
    seq: r['seq']! as int,
    commandId: r['command_id']! as String,
    type: r['type']! as String,
    payload: r['payload']! as String,
    clientTs: (r['client_ts'] as String?) ?? '',
    createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at']! as int),
    sentAt: r['sent_at'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(r['sent_at']! as int),
    attempts: (r['attempts'] as int?) ?? 0,
    quarantined: ((r['quarantined'] as int?) ?? 0) != 0,
    rawStatus: r['raw_status'] as String?,
    lastError: r['last_error'] as String?,
  );

  final int seq;
  final String clientTs;
  final DateTime createdAt;
  final DateTime? sentAt;

  /// Counts answers that did not settle the command: a `retry` result and an
  /// unrecognised status (see [rawStatus]). Transport failures (offline, 5xx, 4xx) and
  /// plain POSTs do not count.
  final int attempts;
  final bool quarantined;
  final String? rawStatus;
  final String? lastError;

  Map<String, dynamic> get payloadMap =>
      (jsonDecode(payload) as Map).cast<String, dynamic>();

  /// The wire command, rebuilt from the stored text (identical on every resend).
  Command toCommand() => Command(
    commandId: commandId,
    type: type,
    payload: jsonDecode(payload) as Object,
    clientTs: clientTs,
  );
}

/// The persistent command queue. [enqueue] stores the command and applies it locally
/// in one transaction; [SyncEngine] sends the rows in order.
class Outbox implements SessionOutbox {
  Outbox(
    this._db, {
    Map<String, CommandSpec>? specs,
    DateTime Function()? now,
    this.onChanged,
    this.onSendable,
  }) : _specs = specs ?? kCommandSpecs,
       _now = now ?? DateTime.now;

  final Database _db;
  final Map<String, CommandSpec> _specs;
  final DateTime Function() _now;

  /// Called after every change to the queue (the engine refreshes its status).
  void Function()? onChanged;

  /// Called when a row that can be sent was added or released (enqueue, release): the
  /// coordinator turns it into a debounced flush.
  void Function()? onSendable;

  Map<String, CommandSpec> get specs => _specs;
  DateTime now() => _now();

  /// Persists the command and runs its `applyLocal` in one transaction. Returns the
  /// new `commandId` (uuid v7).
  Future<String> enqueue(
    String type,
    Map<String, dynamic> payload, {
    DateTime? now,
  }) async {
    final spec = _specs[type];
    if (spec == null) {
      throw ArgumentError.value(type, 'type', 'no CommandSpec registered');
    }
    final at = now ?? _now();
    final id = newId();
    await _db.transaction((tx) async {
      await tx.insert(LocalTables.outbox, {
        'command_id': id,
        'type': type,
        'payload': jsonEncode(payload),
        'client_ts': clientTs(at),
        'created_at': at.millisecondsSinceEpoch,
      });
      await spec.applyLocal(tx, payload, id);
    });
    onChanged?.call();
    onSendable?.call();
    return id;
  }

  @override
  Future<int> count() async =>
      Sqflite.firstIntValue(
        await _db.rawQuery('SELECT count(*) FROM ${LocalTables.outbox}'),
      ) ??
      0;

  @override
  Future<List<OutboxEntry>> pending() async => [
    for (final r in await _db.query(LocalTables.outbox, orderBy: 'seq'))
      OutboxEntry.fromRow(r),
  ];

  /// Rows still to be sent (not quarantined), in order, at most [limit].
  /// [excludeSeqs] skips rows (photo-blocked ones) for the rest of one flush.
  Future<List<OutboxEntry>> sendable({
    int limit = 100,
    Set<int> excludeSeqs = const {},
  }) async => [
    for (final r in await _db.query(
      LocalTables.outbox,
      where: excludeSeqs.isEmpty
          ? 'quarantined = 0'
          : 'quarantined = 0 AND seq NOT IN (${excludeSeqs.join(',')})',
      orderBy: 'seq',
      limit: limit,
    ))
      OutboxEntry.fromRow(r),
  ];

  /// Takes a quarantined command out of quarantine so it is sent again (attempts reset).
  /// Nothing else ever un-quarantines a command, a restart included.
  Future<void> release(String commandId) async {
    await _db.transaction((tx) async {
      await tx.update(
        LocalTables.outbox,
        {
          'quarantined': 0,
          'attempts': 0,
          'raw_status': null,
          'last_error': null,
        },
        where: 'command_id = ?',
        whereArgs: [commandId],
      );
      await clearPhotoGate(tx, commandId);
    });
    onChanged?.call();
    onSendable?.call();
  }

  /// Deletes only rows never sent (`sent_at IS NULL`) that [match] selects. Used for
  /// LAN `in_progress` snapshots; a row that was ever sent is never touched.
  Future<int> supersedeUnsent(bool Function(OutboxEntry) match) async {
    var n = 0;
    for (final r in await _db.query(
      LocalTables.outbox,
      where: 'sent_at IS NULL',
    )) {
      final e = OutboxEntry.fromRow(r);
      if (match(e)) {
        final d = await _db.delete(
          LocalTables.outbox,
          where: 'seq = ? AND sent_at IS NULL',
          whereArgs: [e.seq],
        );
        if (d > 0) await clearPhotoGate(_db, e.commandId);
        n += d;
      }
    }
    if (n > 0) onChanged?.call();
    return n;
  }

  /// Moves every unsent command older than [kCommandExpiry] to `command_log` as
  /// `expired` and deletes it, `payment.record` excepted (P3-5). Runs on
  /// `created_at`, whether or not the command was ever attempted. Returns the count.
  Future<int> expireStale() async {
    final cutoff = _now().subtract(kCommandExpiry).millisecondsSinceEpoch;
    final nowMs = _now().millisecondsSinceEpoch;
    final n = await _db.transaction((tx) async {
      await tx.rawDelete(
        'DELETE FROM ${LocalTables.localPrefs} WHERE key IN '
        "(SELECT '$kPhotoGatePrefix' || command_id FROM ${LocalTables.outbox} "
        'WHERE created_at < ? AND type != ?)',
        [cutoff, kNeverExpireType],
      );
      await tx.rawInsert(
        'INSERT OR IGNORE INTO ${LocalTables.commandLog} '
        '(command_id, type, payload, status, code, message, at, acknowledged) '
        "SELECT command_id, type, payload, 'expired', 'expired', NULL, ?, 0 "
        'FROM ${LocalTables.outbox} WHERE created_at < ? AND type != ?',
        [nowMs, cutoff, kNeverExpireType],
      );
      return tx.delete(
        LocalTables.outbox,
        where: 'created_at < ? AND type != ?',
        whereArgs: [cutoff, kNeverExpireType],
      );
    });
    if (n > 0) onChanged?.call();
    return n;
  }

  /// The one sanctioned drop (P3-6): the typed force-logout.
  @override
  Future<int> dropAllForLogout(DateTime at) async {
    final n = await SqlSessionOutbox(_db).dropAllForLogout(at);
    onChanged?.call();
    return n;
  }
}
