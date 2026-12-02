import 'dart:async';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../db/tables.dart';
import 'outbox.dart';

/// What one [FeedApplier.pullAll] did.
class PullReport {
  /// Pages applied.
  int pages = 0;

  /// Feed entries applied (upserts and deletes), unknown entities excluded.
  int applied = 0;

  /// Entries of an entity this build does not know (skipped, the cursor advanced).
  int skippedUnknownEntity = 0;

  /// The feed was wiped and pulled from cursor 0 (permsKey change, `cursor_ahead` or
  /// an explicit [FeedApplier.resetAndPull]).
  bool reset = false;

  /// A page held a `ChangeOp.unknown`: nothing from it was applied, the cursor did not
  /// move and the app asks the user to update.
  bool updateRequired = false;

  /// The stored cursor when the pull ended.
  int cursor = 0;
}

/// The pull side of sync (docs/SYNC_PROTOCOL.md "Change feed"). Each page is applied
/// in one transaction together with the cursor and `perms_key`, and the unsent outbox
/// is re-projected on top so the user's own pending edits stay visible (Review Focus 2).
class FeedApplier {
  FeedApplier({
    required Database db,
    required SyncApi api,
    required Outbox outbox,
    int pageLimit = 500,
  }) : _db = db,
       _api = api,
       _outbox = outbox,
       _pageLimit = pageLimit;

  final Database _db;
  final SyncApi _api;
  final Outbox _outbox;
  final int _pageLimit;

  Future<void> _tail = Future<void>.value();

  /// The stored cursor (0 before the first pull).
  Future<int> cursor() async =>
      int.tryParse(await _state(_db, SyncStateKeys.cursor) ?? '') ?? 0;

  /// Pulls every page after the stored cursor. Only one pull or reset runs at a time.
  Future<PullReport> pullAll() => _serial(() => _pull(reset: false));

  /// Wipes the feed tables, sets the cursor to 0 and pulls everything again. The
  /// outbox is kept and re-projected (ledger P3-7).
  Future<PullReport> resetAndPull() => _serial(() => _pull(reset: true));

  Future<T> _serial<T>(Future<T> Function() run) {
    final next = _tail.then((_) => run());
    _tail = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  Future<PullReport> _pull({required bool reset}) async {
    final report = PullReport();
    var resetDone = false;
    if (reset) {
      await _reset();
      resetDone = true;
      report.reset = true;
    }
    var guard = 0;
    while (true) {
      final after = await cursor();
      final ChangesPage page;
      try {
        page = await _api.changes(after: after, limit: _pageLimit);
      } on CursorAheadException {
        if (resetDone) rethrow;
        await _reset();
        resetDone = true;
        report.reset = true;
        continue;
      }
      final stored = await _state(_db, SyncStateKeys.permsKey);
      if (stored != null && stored != page.permsKey) {
        // The role or permissions changed: what we hold may be hidden now. A reset
        // clears the stored key, so this cannot repeat.
        await _reset();
        resetDone = true;
        report.reset = true;
        continue;
      }
      if (page.changes.any((c) => c.op == ChangeOp.unknown)) {
        // A newer server speaks an op we cannot read: applying the rest and moving on
        // would lose it for good. Hold the cursor and ask for an update.
        await _setState(_db, SyncStateKeys.updateRequired, '1');
        report.updateRequired = true;
        report.cursor = after;
        return report;
      }
      await _applyPage(page, report);
      report.pages++;
      if (!page.hasMore) break;
      // A server that never advances must not loop us forever.
      if (page.next <= after || ++guard > 100000) break;
    }
    report.cursor = await cursor();
    return report;
  }

  Future<void> _reset() => _db.transaction((tx) async {
    for (final t in kFeedTableNames) {
      await tx.delete(t);
    }
    // Acked projections were wiped with the rows; the feed redelivers the rows.
    await tx.delete(LocalTables.ackedCommands);
    await _setState(tx, SyncStateKeys.cursor, '0');
    await tx.delete(
      LocalTables.syncState,
      where: 'key = ?',
      whereArgs: [SyncStateKeys.permsKey],
    );
    await _reproject(tx);
  });

  Future<void> _applyPage(ChangesPage page, PullReport report) =>
      _db.transaction((tx) async {
        for (final c in page.changes) {
          final spec = feedTableFor(c.entity);
          if (spec == null) {
            report.skippedUnknownEntity++;
            continue;
          }
          switch (c.op) {
            case ChangeOp.upsert:
              final data = c.data;
              if (data == null) continue;
              await tx.insert(
                spec.table,
                spec.toRow(c.id, data),
                conflictAlgorithm: ConflictAlgorithm.replace,
              );
              report.applied++;
            case ChangeOp.delete:
              await tx.delete(spec.table, where: 'id = ?', whereArgs: [c.id]);
              report.applied++;
            case ChangeOp.unknown:
              break; // filtered out before the transaction
          }
        }
        await _setState(tx, SyncStateKeys.cursor, '${page.next}');
        await _setState(tx, SyncStateKeys.permsKey, page.permsKey);
        await _setState(
          tx,
          SyncStateKeys.lastPullAt,
          '${_outbox.now().millisecondsSinceEpoch}',
        );
        await tx.delete(
          LocalTables.syncState,
          where: 'key = ?',
          whereArgs: [SyncStateKeys.updateRequired],
        );
        await _clearAcked(tx, page.next);
        await _reproject(tx);
      });

  /// P3-8 b: the cursor has reached the batch `seq` of acked commands, so the feed has
  /// had its chance to deliver their rows; a projection still `pending = 1` is dropped.
  Future<void> _clearAcked(Transaction tx, int cursor) async {
    final acked = await tx.query(
      LocalTables.ackedCommands,
      columns: ['command_id'],
      where: 'ack_seq <= ?',
      whereArgs: [cursor],
    );
    if (acked.isEmpty) return;
    for (final s in kFeedTables) {
      await tx.rawDelete(
        'DELETE FROM ${s.table} WHERE $kPendingColumn = 1 AND '
        '$kPendingCommandColumn IN (SELECT command_id FROM '
        '${LocalTables.ackedCommands} WHERE ack_seq <= ?)',
        [cursor],
      );
    }
    await tx.delete(
      LocalTables.ackedCommands,
      where: 'ack_seq <= ?',
      whereArgs: [cursor],
    );
  }

  /// Runs `applyLocal` of every unsent command in `seq` order. A quarantined command
  /// is skipped (P3-REPROJ: its projection is a phantom until it is released) except
  /// `payment.record`, which stays visible as pending so cash taken is never hidden.
  Future<void> _reproject(Transaction tx) async {
    for (final r in await tx.query(LocalTables.outbox, orderBy: 'seq')) {
      final e = OutboxEntry.fromRow(r);
      if (e.quarantined && e.type != kNeverExpireType) continue;
      final spec = _outbox.specs[e.type];
      if (spec == null) continue;
      await spec.applyLocal(tx, e.payloadMap, e.commandId);
    }
  }

  static Future<String?> _state(DatabaseExecutor ex, String key) async {
    final rows = await ex.query(
      LocalTables.syncState,
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
    );
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  static Future<void> _setState(
    DatabaseExecutor ex,
    String key,
    String value,
  ) => ex.insert(LocalTables.syncState, {
    'key': key,
    'value': value,
  }, conflictAlgorithm: ConflictAlgorithm.replace);
}
