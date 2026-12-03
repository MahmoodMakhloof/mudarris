import 'dart:convert';

import 'package:mudarris_api/mudarris_api.dart';

import '../../data/db.dart';
import '../../data/keyring_store.dart';

/// The LAN exam credentials of each key, kept in the encrypted DB
/// (`lan_credentials.body`), never in plain prefs. The body holds the tickets
/// (never logged, never sent to the LAN server) and the single-use server-proof
/// challenges.
class LanCredentialsStore {
  LanCredentialsStore({
    required Database db,
    required FamilyApi api,
    required KeyringStore keyring,
    DateTime Function()? clock,
  }) : _db = db,
       _api = api,
       _keyring = keyring,
       _clock = clock ?? DateTime.now;

  /// Fetch fresh credentials when fewer unused challenges than this are left.
  static const lowWater = 5;

  final Database _db;
  final FamilyApi _api;
  final KeyringStore _keyring;
  final DateTime Function() _clock;

  /// Serialises every read-modify-write so two `takeChallenge` calls can never
  /// hand out the same challenge.
  Future<void> _chain = Future.value();

  Future<T> _locked<T>(Future<T> Function() f) {
    final run = _chain.then((_) => f());
    _chain = run.then<void>((_) {}, onError: (_) {});
    return run;
  }

  /// Fetches the credentials online and replaces the stored body. A failure
  /// (offline, 401) leaves what is stored untouched and propagates.
  Future<void> refresh(String entryId) async {
    final token = await _keyring.token(entryId);
    if (token == null) return;
    final c = await _api.lanCredentials(token);
    await _locked(() => _saveIfKeyed(entryId, _encode(c)));
  }

  /// App open: refetches every key's credentials, in the background. Offline
  /// or a dead key is not an error here.
  Future<void> refreshAll() async {
    final List<KeyEntry> entries;
    try {
      entries = await _keyring.entries();
    } catch (_) {
      return;
    }
    for (final e in entries) {
      try {
        await refresh(e.entryId);
      } catch (_) {}
    }
  }

  /// Refreshes only when fewer than [lowWater] challenges are left. Returns
  /// whether it fetched. Errors are swallowed: it is best effort.
  Future<bool> refreshIfLow(String entryId) async {
    try {
      if (await challengeCount(entryId) >= lowWater) return false;
      await refresh(entryId);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<int> challengeCount(String entryId) async =>
      (await _load(entryId))?.challenges.length ?? 0;

  /// Removes and returns one unused challenge of [version], or null. Each
  /// challenge is handed out once.
  Future<LanChallenge?> takeChallenge(String entryId, int version) =>
      _locked(() async {
        final body = await _loadBody(entryId);
        if (body == null) return null;
        final list = (body['challenges'] as List).cast<Map<String, dynamic>>();
        final i = list.indexWhere((c) => (c['version'] as num) == version);
        if (i < 0) return null;
        final taken = Map<String, dynamic>.from(list.removeAt(i));
        await _save(entryId, jsonEncode(body));
        return LanChallenge.fromJson(taken);
      });

  /// The ticket of [version], or null.
  Future<String?> ticket(String entryId, int version) async {
    final c = await _load(entryId);
    if (c == null) return null;
    for (final t in c.tickets) {
      if (t.version == version) return t.ticket;
    }
    return null;
  }

  /// Ticket versions held, newest first.
  Future<List<int>> ticketVersions(String entryId) async =>
      ((await _load(entryId))?.tickets.map((t) => t.version).toList() ??
            <int>[])
        ..sort((a, b) => b.compareTo(a));

  /// Challenge versions that still have an unused challenge, newest first.
  Future<List<int>> challengeVersions(String entryId) async =>
      ((await _load(
              entryId,
            ))?.challenges.map((c) => c.version).toSet().toList() ??
            <int>[])
        ..sort((a, b) => b.compareTo(a));

  Future<String?> tenantId(String entryId) async =>
      (await _load(entryId))?.tenantId;

  Future<void> clear(String entryId) => _db.delete(
    'lan_credentials',
    where: 'entry_id = ?',
    whereArgs: [entryId],
  );

  Future<Map<String, dynamic>?> _loadBody(String entryId) async {
    final rows = await _db.query(
      'lan_credentials',
      columns: ['body'],
      where: 'entry_id = ?',
      whereArgs: [entryId],
    );
    if (rows.isEmpty) return null;
    try {
      final j = jsonDecode(rows.single['body']! as String);
      return j is Map<String, dynamic> ? j : null;
    } on FormatException {
      return null;
    }
  }

  Future<LanCredentials?> _load(String entryId) async {
    final j = await _loadBody(entryId);
    if (j == null) return null;
    try {
      return LanCredentials.fromJson(j);
    } catch (_) {
      return null;
    }
  }

  /// Saves only while the key still exists, checked inside the same database
  /// transaction as the write. The key may have been removed (or dropped on a
  /// 401) while the request was in flight; `KeyringStore.remove` deletes the
  /// key and this row in one transaction too, so the two orders both end with
  /// no row: a late refresh can never bring a removed key's tickets back.
  Future<void> _saveIfKeyed(String entryId, String body) =>
      _db.transaction((txn) async {
        final keyed = await txn.query(
          'keys',
          columns: ['entry_id'],
          where: 'entry_id = ?',
          whereArgs: [entryId],
        );
        if (keyed.isEmpty) return;
        await txn.insert('lan_credentials', {
          'entry_id': entryId,
          'body': body,
          'fetched_at': _clock().millisecondsSinceEpoch,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      });

  Future<void> _save(String entryId, String body) =>
      _db.insert('lan_credentials', {
        'entry_id': entryId,
        'body': body,
        'fetched_at': _clock().millisecondsSinceEpoch,
      }, conflictAlgorithm: ConflictAlgorithm.replace);

  static String _encode(LanCredentials c) => jsonEncode({
    'tenantId': c.tenantId,
    'studentId': c.studentId,
    'tickets': [
      for (final t in c.tickets) {'version': t.version, 'ticket': t.ticket},
    ],
    'challenges': [
      for (final x in c.challenges)
        {'version': x.version, 'nonce': x.nonce, 'proof': x.proof},
    ],
  });
}
