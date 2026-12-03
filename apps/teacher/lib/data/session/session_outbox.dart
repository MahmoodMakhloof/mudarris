import 'package:sqflite_sqlcipher/sqflite.dart';

import '../db/tables.dart';

/// One unsent command, as the force-logout dialog lists it (P3-22).
class PendingCommand {
  const PendingCommand({
    required this.commandId,
    required this.type,
    required this.payload,
  });

  final String commandId;
  final String type;

  /// The JSON payload as stored.
  final String payload;
}

/// What the session layer needs from the outbox: whether unsent work exists and,
/// on a forced logout, dropping it. A stub over the `outbox` table until Task 13's
/// `Outbox` exists; Task 13 may replace [SqlSessionOutbox] with an adapter.
abstract class SessionOutbox {
  /// Unsent commands, quarantined ones included.
  Future<int> count();

  /// Unsent commands in send order.
  Future<List<PendingCommand>> pending();

  /// The one sanctioned drop of queued commands (ruling P3-6): every row moves to
  /// `command_log` as `dropped` (kept for audit) in one transaction.
  Future<int> dropAllForLogout(DateTime at);
}

class SqlSessionOutbox implements SessionOutbox {
  SqlSessionOutbox(this._db);

  final Database _db;

  @override
  Future<int> count() async =>
      Sqflite.firstIntValue(
        await _db.rawQuery('SELECT count(*) FROM ${LocalTables.outbox}'),
      ) ??
      0;

  @override
  Future<List<PendingCommand>> pending() async => [
    for (final r in await _db.query(
      LocalTables.outbox,
      columns: ['command_id', 'type', 'payload'],
      orderBy: 'seq',
    ))
      PendingCommand(
        commandId: r['command_id']! as String,
        type: (r['type'] as String?) ?? '',
        payload: (r['payload'] as String?) ?? '',
      ),
  ];

  @override
  Future<int> dropAllForLogout(DateTime at) => _db.transaction((tx) async {
    await tx.rawInsert(
      'INSERT OR REPLACE INTO ${LocalTables.commandLog} '
      '(command_id, type, payload, status, code, message, at, acknowledged) '
      "SELECT command_id, type, payload, 'dropped', 'logout', NULL, ?, 0 "
      'FROM ${LocalTables.outbox} ORDER BY seq',
      [at.millisecondsSinceEpoch],
    );
    await tx.delete(
      LocalTables.localPrefs,
      where: 'key LIKE ?',
      whereArgs: ['photo_gate:%'],
    );
    // The dropped commands' `pending = 1` projections and local rewrites live in the
    // feed tables: wipe them with the cursor (the `FeedApplier` reset), so a login by
    // the same user pulls the server's values only (A-I1).
    for (final t in kFeedTableNames) {
      await tx.delete(t);
    }
    await tx.delete(LocalTables.ackedCommands);
    await tx.delete(
      LocalTables.syncState,
      where: 'key IN (?, ?, ?)',
      whereArgs: [
        SyncStateKeys.cursor,
        SyncStateKeys.permsKey,
        SyncStateKeys.lastPullAt,
      ],
    );
    return tx.delete(LocalTables.outbox);
  });
}
