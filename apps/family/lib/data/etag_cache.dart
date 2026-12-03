import 'dart:convert';

import 'db.dart';

/// One `http_cache` row: the body exactly as the server sent it and the ETag
/// exactly as received (quotes included). Null ETag: the server sent none.
class CacheRow {
  const CacheRow({
    required this.etag,
    required this.body,
    required this.fetchedAt,
  });
  final String? etag;
  final Map<String, dynamic> body;
  final DateTime fetchedAt;
}

/// The cache key of a request: the path plus its query, keys sorted, so one URL
/// is one row (`/family/attendance?month=2026-12`).
String cacheKey(String path, [Map<String, String>? query]) {
  if (query == null || query.isEmpty) return path;
  final keys = query.keys.toList()..sort();
  return '$path?${keys.map((k) => '${Uri.encodeQueryComponent(k)}=${Uri.encodeQueryComponent(query[k]!)}').join('&')}';
}

/// Per (entry, URL) body and ETag. Bodies of different keys never mix.
class EtagCache {
  EtagCache(this._db);
  final Database _db;

  Future<CacheRow?> read(String entryId, String key) async {
    final rows = await _db.query(
      'http_cache',
      where: 'entry_id = ? AND path = ?',
      whereArgs: [entryId, key],
    );
    if (rows.isEmpty) return null;
    final r = rows.single;
    try {
      final body = jsonDecode(r['body']! as String);
      if (body is! Map<String, dynamic>) return null;
      return CacheRow(
        etag: r['etag'] as String?,
        body: body,
        fetchedAt: DateTime.fromMillisecondsSinceEpoch(
          r['fetched_at']! as int,
          isUtc: true,
        ),
      );
    } on FormatException {
      return null;
    }
  }

  /// A `200`: body and ETag are replaced together.
  Future<void> write(
    String entryId,
    String key,
    Map<String, dynamic> body,
    String? etag,
    DateTime now,
  ) => _db.insert('http_cache', {
    'entry_id': entryId,
    'path': key,
    'etag': etag,
    'body': jsonEncode(body),
    'fetched_at': now.millisecondsSinceEpoch,
  }, conflictAlgorithm: ConflictAlgorithm.replace);

  /// The server says the resource is gone (`404`): forget it.
  Future<void> delete(String entryId, String key) => _db.delete(
    'http_cache',
    where: 'entry_id = ? AND path = ?',
    whereArgs: [entryId, key],
  );

  /// A `304`: only `fetched_at` moves; body and ETag stay.
  Future<void> touch(String entryId, String key, DateTime now) => _db.update(
    'http_cache',
    {'fetched_at': now.millisecondsSinceEpoch},
    where: 'entry_id = ? AND path = ?',
    whereArgs: [entryId, key],
  );
}
