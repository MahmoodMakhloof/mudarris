import 'dart:async';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../core/egypt_defaults.dart';
import '../../core/tenant_clock.dart';
import '../db/tables.dart';
import '../sync/outbox.dart';
import 'profile_repository.dart';

/// Shared by attendance and homework: both are "one mark per (student, group,
/// date)" sessions with the same strict server contract
/// (`apps/api/src/sessions/session-commands.ts`).

const kDateTooFarMessage = 'لا يمكن التسجيل لتاريخ بعد الغد';

/// A mark or clear for a date later than tomorrow (tenant time); the server
/// would reject it, so it is refused before enqueueing.
class SessionDateTooFar implements Exception {
  const SessionDateTooFar();

  String get message => kDateTooFarMessage;

  @override
  String toString() => 'SessionDateTooFar($message)';
}

/// A stored mark row decoded for a repository, with whether its latest write is
/// unconfirmed.
typedef SessionRecord = ({Map<String, dynamic> json, bool pending});

/// Reads, validates and writes the rows of one session table (`attendance` or
/// `homework`) through the outbox.
class SessionStore {
  SessionStore({
    required this.table,
    required Database db,
    required Outbox outbox,
    ProfileAccess? profile,
    DateTime Function()? now,
    Stream<void>? changes,
  }) : _db = db,
       _outbox = outbox,
       _profile = profile,
       _now = now ?? DateTime.now,
       _external = changes;

  final String table;
  final Database _db;
  final Outbox _outbox;
  final ProfileAccess? _profile;
  final DateTime Function() _now;
  final Stream<void>? _external;
  final _ticks = StreamController<void>.broadcast(sync: true);

  /// Today (`YYYY-MM-DD`) in the tenant's timezone, recomputed on every call.
  Future<String> today() async {
    var zone = EgyptDefaults.timezone;
    try {
      final row = await _profile?.watch().first;
      if (row != null) zone = row.timezone;
    } on Object {
      // No profile yet: the Egyptian default, never the device's zone.
    }
    return tenantToday(zone, now: _now());
  }

  Future<List<SessionRecord>> read({
    String? groupId,
    String? date,
    String? studentId,
  }) async {
    final where = <String>[];
    final args = <Object?>[];
    if (groupId != null) {
      where.add('group_id = ?');
      args.add(groupId);
    }
    if (date != null) {
      where.add('date = ?');
      args.add(date);
    }
    if (studentId != null) {
      where.add('student_id = ?');
      args.add(studentId);
    }
    final rows = await _db.query(
      table,
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args,
      orderBy: 'date DESC, id',
    );
    final spec = feedTableFor(table)!;
    return [
      for (final r in rows)
        (
          json: <String, dynamic>{'id': r['id'], ...spec.decodeData(r)},
          pending: r[kPendingColumn] == 1,
        ),
    ];
  }

  Stream<T> live<T>(Future<T> Function() read) {
    late StreamController<T> out;
    StreamSubscription<void>? own;
    StreamSubscription<void>? ext;
    Future<void> emit() async {
      try {
        final v = await read();
        if (!out.isClosed) out.add(v);
      } on Object catch (e) {
        if (!out.isClosed) out.addError(e);
      }
    }

    out = StreamController<T>(
      onListen: () {
        own = _ticks.stream.listen((_) => emit());
        ext = _external?.listen((_) => emit());
        emit();
      },
      onCancel: () async {
        await own?.cancel();
        await ext?.cancel();
      },
    );
    return out.stream;
  }

  /// Validates and enqueues `<kind>.mark`. [status] is the wire value (the
  /// caller has already refused an unknown one).
  Future<void> mark(
    String type, {
    required String studentId,
    required String groupId,
    required String date,
    required String status,
    String? notes,
  }) async {
    final key = await _key(studentId, groupId, date);
    final n = notes?.trim() ?? '';
    if (n.length > 1000) {
      throw ArgumentError.value(notes, 'notes', 'at most 1000 characters');
    }
    await _outbox.enqueue(type, {
      ...key,
      'status': status,
      if (n.isNotEmpty) 'notes': n,
    });
    _ticks.add(null);
  }

  Future<void> clear(
    String type, {
    required String studentId,
    required String groupId,
    required String date,
  }) async {
    final key = await _key(studentId, groupId, date);
    await _outbox.enqueue(type, key);
    _ticks.add(null);
  }

  /// The validated key payload (mirrors the strict server schema and its
  /// "at most tomorrow" rule in the tenant's timezone).
  Future<Map<String, dynamic>> _key(
    String studentId,
    String groupId,
    String date,
  ) async {
    final key = {
      'studentId': _uuid(studentId, 'studentId'),
      'groupId': _uuid(groupId, 'groupId'),
      'date': _date(date),
    };
    if (date.compareTo(addDays(await today(), 1)) > 0) {
      throw const SessionDateTooFar();
    }
    return key;
  }

  static String _uuid(String v, String name) {
    final l = v.toLowerCase();
    if (!RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    ).hasMatch(l)) {
      throw ArgumentError.value(v, name, 'a uuid');
    }
    return l;
  }

  static String _date(String v) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(v)) {
      throw ArgumentError.value(v, 'date', 'YYYY-MM-DD');
    }
    final p = v.split('-').map(int.parse).toList();
    final d = DateTime.utc(p[0], p[1], p[2]);
    if (ymd(d) != v) {
      throw ArgumentError.value(v, 'date', 'a real date');
    }
    return v;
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
