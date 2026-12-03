import 'dart:async';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../core/egypt_defaults.dart';
import '../../core/tenant_clock.dart';
import '../db/tables.dart';
import '../sync/outbox.dart';
import 'profile_repository.dart';
import 'students_repository.dart';

export 'attendance_specs.dart'
    show attendanceSpecs, kMarkAttendance, kViewAttendance;

const kDateTooFarMessage = 'لا يمكن التسجيل لتاريخ بعد الغد';
const kNotACardMessage = 'هذا ليس كارت طالب';

/// A mark or clear for a date later than tomorrow (tenant time); the server
/// would reject it, so it is refused before enqueueing.
class AttendanceDateTooFar implements Exception {
  const AttendanceDateTooFar();

  String get message => kDateTooFarMessage;

  @override
  String toString() => 'AttendanceDateTooFar($message)';
}

/// A scanned QR that is not a student card.
class ScanRejected implements Exception {
  const ScanRejected();

  String get message => kNotACardMessage;

  @override
  String toString() => 'ScanRejected($message)';
}

/// One attendance mark as listed, with whether its latest write is unconfirmed.
class AttendanceEntry {
  const AttendanceEntry(this.row, {required this.pending});

  final AttendanceRow row;
  final bool pending;
}

/// What the attendance screens need; widget tests fake it.
abstract interface class AttendanceAccess {
  /// Today (`YYYY-MM-DD`) in the tenant's timezone.
  Future<String> today();

  Future<List<AttendanceEntry>> forSession(String groupId, String date);
  Stream<List<AttendanceEntry>> watchSession(String groupId, String date);

  /// Every mark of one student, newest day first.
  Stream<List<AttendanceEntry>> watchStudent(String studentId);

  Future<void> mark({
    required String studentId,
    required String groupId,
    required String date,
    required AttendanceStatus status,
    String? notes,
  });

  Future<void> clear({
    required String studentId,
    required String groupId,
    required String date,
  });
}

/// Attendance: reads the `attendance` feed table, writes through the outbox
/// (`attendance.mark`, `attendance.clear`).
class AttendanceRepository implements AttendanceAccess {
  AttendanceRepository({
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

  final Database _db;
  final Outbox _outbox;
  final ProfileAccess? _profile;
  final DateTime Function() _now;
  final Stream<void>? _external;
  final _ticks = StreamController<void>.broadcast(sync: true);

  @override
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

  Future<List<AttendanceEntry>> _read({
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
      'attendance',
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args,
      orderBy: 'date DESC, id',
    );
    final spec = feedTableFor('attendance')!;
    return [
      for (final r in rows)
        AttendanceEntry(
          AttendanceRow.fromJson({'id': r['id'], ...spec.decodeData(r)}),
          pending: r[kPendingColumn] == 1,
        ),
    ];
  }

  Stream<T> _live<T>(Future<T> Function() read) {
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

  @override
  Future<List<AttendanceEntry>> forSession(String groupId, String date) =>
      _read(groupId: groupId, date: date);

  @override
  Stream<List<AttendanceEntry>> watchSession(String groupId, String date) =>
      _live(() => _read(groupId: groupId, date: date));

  @override
  Stream<List<AttendanceEntry>> watchStudent(String studentId) =>
      _live(() => _read(studentId: studentId));

  @override
  Future<void> mark({
    required String studentId,
    required String groupId,
    required String date,
    required AttendanceStatus status,
    String? notes,
  }) async {
    final key = await _key(studentId, groupId, date);
    if (status == AttendanceStatus.unknown) {
      throw ArgumentError.value(status, 'status', 'present, absent or late');
    }
    final n = notes?.trim() ?? '';
    if (n.length > 1000) {
      throw ArgumentError.value(notes, 'notes', 'at most 1000 characters');
    }
    await _outbox.enqueue('attendance.mark', {
      ...key,
      'status': status.wire,
      if (n.isNotEmpty) 'notes': n,
    });
    _ticks.add(null);
  }

  @override
  Future<void> clear({
    required String studentId,
    required String groupId,
    required String date,
  }) async {
    final key = await _key(studentId, groupId, date);
    await _outbox.enqueue('attendance.clear', key);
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
      throw const AttendanceDateTooFar();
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

/// Resolves a scanned QR payload to a student by card code.
abstract interface class CardResolver {
  /// The student of the card, or null when no live student has it. Throws
  /// [ScanRejected] when the payload is not a card code at all.
  Future<StudentRow?> resolve(String qrPayload);
}

class ScanResolver implements CardResolver {
  ScanResolver(this._students);

  final StudentsAccess _students;

  @override
  Future<StudentRow?> resolve(String qrPayload) async {
    final code = qrPayload.trim().toUpperCase();
    if (!isCardCode(code)) throw const ScanRejected();
    for (final e in await _students.watch(query: code).first) {
      if (e.student.cardCode == code) return e.student;
    }
    return null;
  }
}
