import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../core/tenant_clock.dart';
import '../db/tables.dart';
import '../sync/outbox.dart';
import 'live_table.dart';
import 'profile_repository.dart';

/// Shared by attendance and homework: both are "one mark per (student, group,
/// date)" sessions with the same strict server contract
/// (`apps/api/src/sessions/session-commands.ts`).

const kDateTooFarMessage = 'ماينفعش تسجّل ليوم بعد بكرة';

/// A mark or clear for a date later than tomorrow (tenant time); the server
/// would reject it, so it is refused before enqueueing.
class SessionDateTooFar implements Exception {
  const SessionDateTooFar();

  String get message => kDateTooFarMessage;

  @override
  String toString() => 'SessionDateTooFar($message)';
}

/// Reads, validates and writes the rows of one session table (`attendance` or
/// `homework`) through the outbox.
class SessionStore {
  SessionStore({
    required String table,
    required Database db,
    required Outbox outbox,
    ProfileAccess? profile,
    DateTime Function()? now,
    Stream<void>? changes,
  }) : _rows = LiveTable(
         table: table,
         db: db,
         outbox: outbox,
         profile: profile,
         now: now,
         changes: changes,
       );

  final LiveTable _rows;

  /// Today (`YYYY-MM-DD`) in the tenant's timezone, recomputed on every call.
  Future<String> today() => _rows.today();

  Future<List<StoredRow>> read({
    String? groupId,
    String? date,
    String? studentId,
  }) {
    final where = {
      'group_id': ?groupId,
      'date': ?date,
      'student_id': ?studentId,
    };
    return _rows.read(
      where: where.isEmpty
          ? null
          : [for (final c in where.keys) '$c = ?'].join(' AND '),
      args: [...where.values],
    );
  }

  /// The rows of any condition, newest day first.
  Future<List<StoredRow>> readWhere(String where, List<Object?> args) =>
      _rows.read(where: where, args: args);

  Stream<T> live<T>(Future<T> Function() read) => _rows.live(read);

  /// Validates and enqueues `<kind>.mark`. [status] is the wire value (the
  /// caller has already refused an unknown one).
  Future<void> mark(
    String type, {
    required String studentId,
    required String groupId,
    required String date,
    required String status,
    String? notes,
  }) async => _rows.send(type, {
    ...await _key(studentId, groupId, date),
    'status': status,
    'notes': ?wireText(notes, 'notes', max: 1000),
  });

  Future<void> clear(
    String type, {
    required String studentId,
    required String groupId,
    required String date,
  }) async => _rows.send(type, await _key(studentId, groupId, date));

  /// The validated key payload (mirrors the strict server schema and its
  /// "at most tomorrow" rule in the tenant's timezone).
  Future<Map<String, dynamic>> _key(
    String studentId,
    String groupId,
    String date,
  ) async {
    final key = {
      'studentId': wireId(studentId, 'studentId'),
      'groupId': wireId(groupId, 'groupId'),
      'date': wireDate(date),
    };
    if (date.compareTo(addDays(await today(), 1)) > 0) {
      throw const SessionDateTooFar();
    }
    return key;
  }
}

/// The stored row of a natural key, by the key columns (not only the id), so a
/// row under another id is reused and the key is never doubled.
Future<Map<String, Object?>?> _byKey(
  Transaction tx,
  String table,
  String studentId,
  String groupId,
  String date,
) async {
  final rows = await tx.query(
    table,
    where: 'student_id = ? AND group_id = ? AND date = ?',
    whereArgs: [studentId, groupId, date],
    limit: 1,
  );
  return rows.isEmpty ? null : rows.first;
}

/// `<kind>.mark` projection: upsert on (student, group, date). An authoritative
/// row (`pending = 0`) is updated in place and stays authoritative; a pending
/// row follows the latest command; a missing key inserts a pending row.
/// Idempotent, so re-projection is safe.
Future<void> applySessionMark(
  Transaction tx,
  SessionKind kind,
  String table,
  Map<String, dynamic> p,
  String commandId,
) async {
  final spec = feedTableFor(table)!;
  final studentId = p['studentId']! as String;
  final groupId = p['groupId']! as String;
  final date = p['date']! as String;
  final existing = await _byKey(tx, table, studentId, groupId, date);
  final id =
      (existing?['id'] as String?) ??
      sessionRowId(kind, studentId, groupId, date);
  final old = existing == null ? null : spec.decodeData(existing);
  final data = <String, dynamic>{
    'id': id,
    'studentId': studentId,
    'groupId': groupId,
    'date': date,
    'status': p['status'],
    'notes': p['notes'],
    'markedBy': old?['markedBy'],
  };
  final pending = existing == null || existing[kPendingColumn] == 1;
  final row = spec.toRow(
    id,
    data,
    pending: pending,
    pendingCommandId: pending
        ? commandId
        : existing[kPendingCommandColumn] as String?,
  );
  if (existing == null) {
    await tx.insert(
      spec.table,
      row,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  } else {
    await tx.update(spec.table, row, where: 'id = ?', whereArgs: [id]);
  }
}

/// `<kind>.clear` projection: removes the row of the key (pending or
/// authoritative); nothing there is a no-op.
Future<void> applySessionClear(
  Transaction tx,
  String table,
  Map<String, dynamic> p,
) async {
  await tx.delete(
    table,
    where: 'student_id = ? AND group_id = ? AND date = ?',
    whereArgs: [p['studentId'], p['groupId'], p['date']],
  );
}
