import 'dart:math';

import 'arabic_name.dart';
import 'db.dart';
import 'keyring_store.dart';

class ChildGroup {
  const ChildGroup({
    required this.groupId,
    required this.displayName,
    required this.manual,
    required this.entries,
  });
  final String groupId;
  final String displayName;
  final bool manual;
  final List<KeyEntry> entries;
}

/// Local grouping of keys that belong to the same child across teachers.
class ChildGroups {
  ChildGroups(this._db);
  final Database _db;

  static bool _namesMatch(String a, String b) {
    if (a == b) return true;
    final x = a.split(' ');
    final y = b.split(' ');
    final shorter = x.length <= y.length ? x : y;
    final longer = identical(shorter, x) ? y : x;
    if (shorter.length < 2) return false;
    for (var i = 0; i < shorter.length; i++) {
      if (shorter[i] != longer[i]) return false;
    }
    return true;
  }

  String _newId() {
    final r = Random.secure();
    return 'g${List.generate(8, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
  }

  /// The group of [e]: kept if it already has one, else an automatic group whose
  /// member's normalised name matches, else a new group named after the child.
  Future<String> assign(KeyEntry e) => _db.transaction((txn) async {
    final cur = await txn.query(
      'keys',
      columns: ['group_id'],
      where: 'entry_id = ?',
      whereArgs: [e.entryId],
    );
    if (cur.isEmpty) throw StateError('no such entry');
    final have = cur.single['group_id'] as String?;
    if (have != null) return have;

    final name = normalizeArabicName(e.studentName);
    final members = await txn.rawQuery(
      'SELECT k.student_name AS n, k.group_id AS g FROM keys k '
      'JOIN child_groups c ON c.group_id = k.group_id '
      'WHERE c.manual = 0 AND k.entry_id <> ? ORDER BY c.sort_order, k.added_at',
      [e.entryId],
    );
    String? found;
    for (final m in members) {
      if (_namesMatch(name, normalizeArabicName(m['n']! as String))) {
        found = m['g']! as String;
        break;
      }
    }
    final gid = found ?? await _create(txn, e.studentName, manual: false);
    await txn.update(
      'keys',
      {'group_id': gid},
      where: 'entry_id = ?',
      whereArgs: [e.entryId],
    );
    return gid;
  });

  Future<String> _create(
    DatabaseExecutor db,
    String name, {
    required bool manual,
  }) async {
    final max = await db.rawQuery(
      'SELECT COALESCE(MAX(sort_order), -1) AS m FROM child_groups',
    );
    final id = _newId();
    await db.insert('child_groups', {
      'group_id': id,
      'display_name': name,
      'manual': manual ? 1 : 0,
      'sort_order': (max.single['m']! as int) + 1,
    });
    return id;
  }

  Future<void> rename(String groupId, String name) => _db.update(
    'child_groups',
    {'display_name': name},
    where: 'group_id = ?',
    whereArgs: [groupId],
  );

  /// Moves every entry of [b] into [a] and deletes [b].
  Future<void> merge(String a, String b) async {
    if (a == b) return;
    await _db.transaction((txn) async {
      final exists = await txn.query(
        'child_groups',
        columns: ['group_id'],
        where: 'group_id = ?',
        whereArgs: [a],
      );
      if (exists.isEmpty) throw StateError('no such group');
      await txn.update(
        'keys',
        {'group_id': a},
        where: 'group_id = ?',
        whereArgs: [b],
      );
      await txn.delete('child_groups', where: 'group_id = ?', whereArgs: [b]);
    });
  }

  /// Moves the entry to a new manual group (never auto-matched).
  Future<String> split(String entryId) => _db.transaction((txn) async {
    final rows = await txn.query(
      'keys',
      where: 'entry_id = ?',
      whereArgs: [entryId],
    );
    if (rows.isEmpty) throw StateError('no such entry');
    final e = KeyEntry.fromRow(rows.single);
    final gid = await _create(txn, e.studentName, manual: true);
    await txn.update(
      'keys',
      {'group_id': gid},
      where: 'entry_id = ?',
      whereArgs: [entryId],
    );
    if (e.groupId != null) await deleteGroupIfEmpty(txn, e.groupId!);
    return gid;
  });

  static const _lastPref = 'last_child';

  /// The child to open the app on: the one looked at last, or else the first. Null while there is no code on this phone.
  Future<String?> toOpen() async {
    final all = [for (final g in await groups()) g.groupId];
    if (all.isEmpty) return null;
    final last = await _db.query(
      'prefs',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [_lastPref],
    );
    final id = last.isEmpty ? null : last.single['value']! as String;
    return all.contains(id) ? id : all.first;
  }

  Future<void> remember(String groupId) => _db.insert('prefs', {
    'key': _lastPref,
    'value': groupId,
  }, conflictAlgorithm: ConflictAlgorithm.replace);

  Future<List<ChildGroup>> groups() async {
    final gs = await _db.query('child_groups', orderBy: 'sort_order, group_id');
    final ks = [
      for (final r in await _db.query('keys', orderBy: 'added_at, entry_id'))
        KeyEntry.fromRow(r),
    ];
    return [
      for (final g in gs)
        ChildGroup(
          groupId: g['group_id']! as String,
          displayName: g['display_name']! as String,
          manual: (g['manual'] as int) == 1,
          entries: [
            for (final k in ks)
              if (k.groupId == g['group_id']) k,
          ],
        ),
    ];
  }
}
