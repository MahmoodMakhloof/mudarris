import 'dart:io';

import 'db.dart';
import 'push_unregister_queue.dart';

/// The «يرجى إعادة مسح الأكواد» reset: the database cannot be opened (a lost
/// or corrupt key, a database from a newer build), so the local data goes and
/// the user scans the cards again.
///
/// - the database file and its journal siblings in [databasePath] (a directory)
///   are deleted;
/// - the database key is deleted (a fresh one is minted on the next start);
/// - every `key_*` device token moves to the push-unregister queue, so the
///   server stops pushing to those codes on the next start;
/// - the per-install LAN device id stays.
Future<void> resetFamilyLocalData({
  required SecureKv kv,
  required String databasePath,
}) async {
  final path = '$databasePath/$familyDbFileName';
  for (final suffix in const ['', '-journal', '-wal', '-shm']) {
    final f = File('$path$suffix');
    if (await f.exists()) await f.delete();
  }
  // Tokens first: the DB key goes last, so a failure part-way leaves a state a
  // second attempt completes.
  await PushUnregisterQueue.adoptOrphanTokens(kv);
  await kv.delete(familyDbKeyName);
}
