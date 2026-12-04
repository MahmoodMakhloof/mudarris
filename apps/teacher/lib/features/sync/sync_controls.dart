import 'dart:async';
import 'dart:convert';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../data/db/tables.dart';
import '../../data/sync/outbox.dart';
import '../../data/sync/sync_engine.dart';
import '../money/money_labels.dart';

/// One command in the outbox, as the sync status page shows it.
class QueuedCommand {
  const QueuedCommand({
    required this.commandId,
    required this.type,
    required this.createdAt,
    this.attempts = 0,
    this.lastError,
    this.detail,
  });

  final String commandId;
  final String type;
  final DateTime createdAt;
  final int attempts;
  final String? lastError;

  /// For a `payment.*` command: `student - month - amount` (null when unreadable).
  final String? detail;
}

/// A rejected or expired command kept in `command_log` until acknowledged.
class CommandLogEntry {
  const CommandLogEntry({
    required this.commandId,
    required this.type,
    required this.status,
    required this.code,
    required this.at,
    this.detail,
    this.details,
  });

  final String commandId;
  final String type;

  /// For a `payment.*` command: `student - month - amount`, read from the stored
  /// payload, so a refused payment is never an anonymous line (A-I3).
  final String? detail;

  /// `rejected` or `expired`.
  final String status;
  final String? code;
  final DateTime? at;

  /// The server's rejection `details` (plan-limit: resource, limit, used); null if none.
  final Map<String, dynamic>? details;

  bool get isExpired => status == 'expired';
}

/// Everything the sync status page draws, read in one go.
class SyncSnapshot {
  const SyncSnapshot({
    required this.status,
    this.pending = const [],
    this.quarantined = const [],
    this.log = const [],
    this.lastPullAt,
  });

  final SyncStatus status;

  /// Commands waiting to be sent (not quarantined), in send order.
  final List<QueuedCommand> pending;

  /// Commands parked in quarantine; `payment.record` first (see [DbSyncControls]).
  final List<QueuedCommand> quarantined;

  /// Unacknowledged rejected and expired commands.
  final List<CommandLogEntry> log;
  final DateTime? lastPullAt;
}

/// What the shell's sync indicator and the sync status page need from the sync
/// layer. The production implementation is [DbSyncControls].
abstract class SyncControls {
  /// The current status, then every change.
  Stream<SyncStatus> watch();

  Future<SyncSnapshot> snapshot();

  /// Takes a quarantined command out of quarantine (`Outbox.release`) and then
  /// syncs, so it is sent again.
  Future<void> retryQuarantined(String commandId);

  /// Marks one rejected or expired entry as seen.
  Future<void> acknowledge(String commandId);

  Future<void> syncNow();
}

/// [SyncControls] over the tenant DB, the [Outbox] and the coordinator.
class DbSyncControls implements SyncControls {
  DbSyncControls({
    required Database db,
    required Outbox outbox,
    required Future<SyncStatus> Function() readStatus,
    required Stream<SyncStatus> statuses,
    required Future<void> Function() syncNow,
    required Future<void> Function() refreshStatus,
  }) : _db = db,
       _outbox = outbox,
       _readStatus = readStatus,
       _statuses = statuses,
       _syncNow = syncNow,
       _refreshStatus = refreshStatus;

  final Database _db;
  final Outbox _outbox;
  final Future<SyncStatus> Function() _readStatus;
  final Stream<SyncStatus> _statuses;
  final Future<void> Function() _syncNow;
  final Future<void> Function() _refreshStatus;

  @override
  Stream<SyncStatus> watch() async* {
    yield await _readStatus();
    yield* _statuses;
  }

  @override
  Future<SyncSnapshot> snapshot() async {
    final status = await _readStatus();
    final queued = <QueuedCommand>[];
    final parked = <QueuedCommand>[];
    for (final e in await _outbox.pending()) {
      final c = QueuedCommand(
        commandId: e.commandId,
        type: e.type,
        createdAt: e.createdAt,
        attempts: e.attempts,
        lastError: e.lastError,
        detail: await _paymentDetail(e.type, e.payload),
      );
      (e.quarantined ? parked : queued).add(c);
    }
    // A quarantined payment is cash the teacher took: it goes first. Within a
    // group the send order (outbox `seq`) is kept (List.sort is not stable, so
    // partition instead).
    final payments = parked.where((c) => c.type == kNeverExpireType);
    final others = parked.where((c) => c.type != kNeverExpireType);

    final rows = await _db.query(
      LocalTables.commandLog,
      where: "status IN ('rejected', 'expired') AND acknowledged = 0",
      orderBy: 'at DESC',
    );
    final lastPull = await _db.query(
      LocalTables.syncState,
      where: 'key = ?',
      whereArgs: [SyncStateKeys.lastPullAt],
    );
    final ms = lastPull.isEmpty
        ? null
        : int.tryParse('${lastPull.first['value']}');
    return SyncSnapshot(
      status: status,
      pending: queued,
      quarantined: [...payments, ...others],
      log: [
        for (final r in rows)
          CommandLogEntry(
            commandId: r['command_id']! as String,
            type: (r['type'] as String?) ?? '',
            status: r['status']! as String,
            code: r['code'] as String?,
            details: _decodeDetails(r['details']),
            at: r['at'] == null
                ? null
                : DateTime.fromMillisecondsSinceEpoch(r['at']! as int),
            detail: await _paymentDetail(
              (r['type'] as String?) ?? '',
              (r['payload'] as String?) ?? '',
            ),
          ),
      ],
      lastPullAt: ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms),
    );
  }

  static Map<String, dynamic>? _decodeDetails(Object? raw) {
    if (raw is! String) return null;
    try {
      final v = jsonDecode(raw);
      return v is Map ? v.cast<String, dynamic>() : null;
    } on Object {
      return null;
    }
  }

  /// `student - month - amount` of a `payment.*` payload (student looked up in the
  /// local table; falls back to a generic word when it is gone).
  Future<String?> _paymentDetail(String type, String payload) async {
    if (!type.startsWith('payment.')) return null;
    try {
      final p = (jsonDecode(payload) as Map).cast<String, dynamic>();
      final parts = <String>[];
      final sid = p['studentId'];
      if (sid is String) {
        final rows = await _db.query(
          'students',
          columns: ['data'],
          where: 'id = ?',
          whereArgs: [sid],
          limit: 1,
        );
        String? name;
        if (rows.isNotEmpty) {
          final d = jsonDecode(rows.first['data']! as String);
          if (d is Map && d['name'] is String) name = d['name'] as String;
        }
        parts.add(name ?? 'طالب غير معروف');
      }
      final month = p['month'];
      if (month is String) parts.add(monthLabelAr(month));
      final amount = p['amount'];
      if (amount is String) parts.add(egp(Money.parse(amount)));
      return parts.isEmpty ? null : parts.join(' - ');
    } on Object {
      return null;
    }
  }

  @override
  Future<void> retryQuarantined(String commandId) async {
    await _outbox.release(commandId);
    await _syncNow();
  }

  @override
  Future<void> acknowledge(String commandId) async {
    await _db.update(
      LocalTables.commandLog,
      {'acknowledged': 1},
      where: 'command_id = ?',
      whereArgs: [commandId],
    );
    await _refreshStatus();
  }

  @override
  Future<void> syncNow() => _syncNow();
}
