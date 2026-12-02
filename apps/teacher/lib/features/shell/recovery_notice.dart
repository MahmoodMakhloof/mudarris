import 'dart:convert';

import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../data/db/tables.dart';
import '../../data/session/session_store.dart';

/// The one-time notice that the local database could not be read and a fresh one
/// was opened (Review Focus 5, P3-22).
class RecoveryNotice {
  const RecoveryNotice({required this.at, required this.lost});

  final DateTime? at;

  /// Unsent commands lost with the old file; null when they could not be counted
  /// (the outbox is unreadable when the key is gone).
  final int? lost;
}

/// Where the shell reads and clears the notice.
abstract class RecoveryNoticeSource {
  Future<RecoveryNotice?> read();

  /// Deletes the flag so the notice is shown once.
  Future<void> dismiss();
}

/// The flag `AuthCubit` writes to `local_prefs` after `openTenantDb` recovered.
class DbRecoveryNoticeStore implements RecoveryNoticeSource {
  DbRecoveryNoticeStore(this._db);

  /// The current tenant DB (it changes with the tenant).
  final Database? Function() _db;

  @override
  Future<RecoveryNotice?> read() async {
    final db = _db();
    if (db == null || !db.isOpen) return null;
    final rows = await db.query(
      LocalTables.localPrefs,
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [SessionPrefKeys.dbRecoveryNotice],
    );
    if (rows.isEmpty) return null;
    try {
      final j = jsonDecode(rows.first['value']! as String) as Map;
      final at = j['at'];
      final lost = j['lost'];
      return RecoveryNotice(
        at: at is int ? DateTime.fromMillisecondsSinceEpoch(at) : null,
        lost: lost is int ? lost : null,
      );
    } on Object {
      // The flag exists, so the recovery happened; only the details are unreadable.
      return const RecoveryNotice(at: null, lost: null);
    }
  }

  @override
  Future<void> dismiss() async {
    final db = _db();
    if (db == null || !db.isOpen) return;
    await db.delete(
      LocalTables.localPrefs,
      where: 'key = ?',
      whereArgs: [SessionPrefKeys.dbRecoveryNotice],
    );
  }
}
