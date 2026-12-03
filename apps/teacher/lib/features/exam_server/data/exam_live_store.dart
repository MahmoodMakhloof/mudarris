import 'dart:convert';

import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../../data/db/tables.dart';

/// A running exam as last written to disk.
class ExamLiveSnapshot {
  const ExamLiveSnapshot({
    required this.state,
    required this.sessions,
    required this.updatedAt,
  });

  final Map<String, dynamic> state;
  final Map<String, Map<String, dynamic>> sessions;
  final DateTime updatedAt;
}

/// Working copy of a running exam on the teacher's device, so that a killed app
/// does not take the students' answers with it: the exam-wide state and one JSON
/// per student session.
///
/// Local only (`local_prefs`, key `exam_live:<examId>`); never synced. It is NOT
/// where snapshot revisions live (`lan_exam_state`, see `SubmissionSink`).
class ExamLiveStore {
  ExamLiveStore(this._db, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final Database _db;
  final DateTime Function() _now;

  String _key(String examId) => 'exam_live:$examId';

  /// Writes the exam-wide [state] and the given [sessions] (student id ->
  /// session). Sessions not passed are kept as they are.
  Future<void> save(
    String examId,
    Map<String, dynamic> state,
    Map<String, Map<String, dynamic>> sessions,
  ) => _db.transaction((tx) async {
    final merged = <String, Map<String, dynamic>>{
      ...await _sessionsIn(tx, examId),
      ...sessions,
    };
    await tx.insert(LocalTables.localPrefs, {
      'key': _key(examId),
      'value': jsonEncode({
        'state': state,
        'sessions': merged,
        'updatedAt': _now().toUtc().toIso8601String(),
      }),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  });

  Future<Map<String, Map<String, dynamic>>> _sessionsIn(
    DatabaseExecutor ex,
    String examId,
  ) async {
    final raw = await _read(ex, examId);
    if (raw == null) return {};
    return {
      for (final e in (raw['sessions'] as Map? ?? const {}).entries)
        e.key as String: (e.value as Map).cast<String, dynamic>(),
    };
  }

  Future<Map<String, dynamic>?> _read(
    DatabaseExecutor ex,
    String examId,
  ) async {
    final rows = await ex.query(
      LocalTables.localPrefs,
      where: 'key = ?',
      whereArgs: [_key(examId)],
    );
    if (rows.isEmpty) return null;
    try {
      return (jsonDecode(rows.first['value']! as String) as Map)
          .cast<String, dynamic>();
    } on Object {
      return null;
    }
  }

  Future<void> removeSession(String examId, String studentId) =>
      _db.transaction((tx) async {
        final raw = await _read(tx, examId);
        if (raw == null) return;
        final sessions = await _sessionsIn(tx, examId)
          ..remove(studentId);
        raw['sessions'] = sessions;
        await tx.insert(LocalTables.localPrefs, {
          'key': _key(examId),
          'value': jsonEncode(raw),
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      });

  Future<ExamLiveSnapshot?> load(String examId) async {
    final raw = await _read(_db, examId);
    if (raw == null) return null;
    return ExamLiveSnapshot(
      state: (raw['state'] as Map? ?? const {}).cast<String, dynamic>(),
      sessions: await _sessionsIn(_db, examId),
      updatedAt: DateTime.tryParse(raw['updatedAt'] as String? ?? '') ?? _now(),
    );
  }

  Future<void> clear(String examId) => _db.delete(
    LocalTables.localPrefs,
    where: 'key = ?',
    whereArgs: [_key(examId)],
  );
}
