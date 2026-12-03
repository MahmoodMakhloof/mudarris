import 'dart:math';

import 'package:mudarris_api/mudarris_api.dart';

import 'db.dart';

/// One redeemed code. Deliberately carries no token: it lives only in secure
/// storage (`key_<entryId>`), and [toString] shows no secret.
class KeyEntry {
  const KeyEntry({
    required this.entryId,
    required this.scope,
    required this.studentId,
    required this.studentName,
    required this.tenantId,
    required this.tenantName,
    required this.groupId,
    required this.addedAt,
    required this.pushRegistered,
  });

  factory KeyEntry.fromRow(Map<String, Object?> r) => KeyEntry(
    entryId: r['entry_id']! as String,
    scope: FamilyScope.decode(r['scope']),
    studentId: r['student_id']! as String,
    studentName: r['student_name']! as String,
    tenantId: r['tenant_id']! as String,
    tenantName: r['tenant_name']! as String,
    groupId: r['group_id'] as String?,
    addedAt: r['added_at']! as int,
    pushRegistered: (r['push_registered'] as int? ?? 0) == 1,
  );

  final String entryId;
  final FamilyScope scope;
  final String studentId;
  final String studentName;
  final String tenantId;
  final String tenantName;
  final String? groupId;
  final int addedAt;
  final bool pushRegistered;

  @override
  String toString() =>
      'KeyEntry($entryId, ${scope.wire}, $tenantId/$studentId)';
}

String _newId() {
  final r = Random.secure();
  return List.generate(
    16,
    (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

class KeyringStore {
  KeyringStore(this._db, this._kv, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final Database _db;
  final SecureKv _kv;
  final DateTime Function() _clock;

  static String tokenKey(String entryId) => 'key_$entryId';

  /// Upsert on (tenant_id, student_id, scope): a re-scan replaces the token and
  /// the display fields and keeps `entry_id` and `group_id`. [code] is accepted
  /// for the call site but never stored.
  Future<KeyEntry> add(RedeemResult r, String code) {
    // Serialised: two concurrent adds for one identity must not both insert;
    // the second then takes the upsert path.
    final run = _addChain.then((_) => _add(r));
    _addChain = run.then<void>((_) {}, onError: (_) {});
    return run;
  }

  Future<void> _addChain = Future.value();

  Future<KeyEntry> _add(RedeemResult r) async {
    final existing = await _db.query(
      'keys',
      where: 'tenant_id = ? AND student_id = ? AND scope = ?',
      whereArgs: [r.tenant.id, r.student.id, r.scope.wire],
    );
    if (existing.isNotEmpty) {
      final id = existing.single['entry_id']! as String;
      await _kv.write(tokenKey(id), r.deviceToken);
      await _db.update(
        'keys',
        {
          'student_name': r.student.name,
          'tenant_name': r.tenant.displayName,
          'push_registered': 0,
        },
        where: 'entry_id = ?',
        whereArgs: [id],
      );
      return (await byId(id))!;
    }
    final id = _newId();
    // Token first: a failed write leaves nothing behind; a failed insert rolls
    // the token back.
    await _kv.write(tokenKey(id), r.deviceToken);
    try {
      await _db.insert('keys', {
        'entry_id': id,
        'scope': r.scope.wire,
        'student_id': r.student.id,
        'student_name': r.student.name,
        'tenant_id': r.tenant.id,
        'tenant_name': r.tenant.displayName,
        'added_at': _clock().millisecondsSinceEpoch,
        'push_registered': 0,
      });
    } catch (_) {
      try {
        await _kv.delete(tokenKey(id));
      } catch (_) {}
      rethrow;
    }
    return (await byId(id))!;
  }

  Future<List<KeyEntry>> entries() async => [
    for (final r in await _db.query('keys', orderBy: 'added_at, entry_id'))
      KeyEntry.fromRow(r),
  ];

  Future<KeyEntry?> byId(String id) async {
    final rows = await _db.query(
      'keys',
      where: 'entry_id = ?',
      whereArgs: [id],
    );
    return rows.isEmpty ? null : KeyEntry.fromRow(rows.single);
  }

  /// A code re-issued with the other scope: the stored scope follows the
  /// server's `/family/me` (P4-15d). Returns true only when the scope changed;
  /// then that entry's cached bodies go too, in the same transaction, so a
  /// parent's money bodies never survive a change to student. A clash with an
  /// existing entry of that scope (the unique identity index) leaves everything
  /// alone and returns false; every other database error propagates.
  Future<bool> updateScope(String entryId, FamilyScope scope) async {
    if (scope == FamilyScope.unknown) return false;
    try {
      return await _db.transaction((txn) async {
        final n = await txn.update(
          'keys',
          {'scope': scope.wire},
          where: 'entry_id = ? AND scope <> ?',
          whereArgs: [entryId, scope.wire],
        );
        if (n == 0) return false;
        await txn.delete(
          'http_cache',
          where: 'entry_id = ?',
          whereArgs: [entryId],
        );
        return true;
      });
    } on DatabaseException catch (e) {
      if (e.isUniqueConstraintError()) return false;
      rethrow;
    }
  }

  /// Marks [entryId]'s push registration as done (false: to be redone).
  Future<void> setPushRegistered(String entryId, {bool value = true}) =>
      _db.update(
        'keys',
        {'push_registered': value ? 1 : 0},
        where: 'entry_id = ?',
        whereArgs: [entryId],
      );

  /// Null when there is no token. A storage error propagates.
  Future<String?> token(String entryId) => _kv.read(tokenKey(entryId));

  /// Token first (a failure aborts with the DB untouched), then one transaction
  /// for the key row, cache rows, LAN credentials and the group if now empty.
  Future<void> remove(String entryId) async {
    await _kv.delete(tokenKey(entryId));
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'keys',
        columns: ['group_id'],
        where: 'entry_id = ?',
        whereArgs: [entryId],
      );
      await txn.delete(
        'http_cache',
        where: 'entry_id = ?',
        whereArgs: [entryId],
      );
      await txn.delete(
        'lan_credentials',
        where: 'entry_id = ?',
        whereArgs: [entryId],
      );
      await txn.delete('keys', where: 'entry_id = ?', whereArgs: [entryId]);
      final gid = rows.isEmpty ? null : rows.single['group_id'] as String?;
      if (gid != null) await deleteGroupIfEmpty(txn, gid);
    });
  }
}

Future<void> deleteGroupIfEmpty(DatabaseExecutor db, String groupId) async {
  final left = await db.query(
    'keys',
    columns: ['entry_id'],
    where: 'group_id = ?',
    whereArgs: [groupId],
    limit: 1,
  );
  if (left.isEmpty) {
    await db.delete(
      'child_groups',
      where: 'group_id = ?',
      whereArgs: [groupId],
    );
  }
}
