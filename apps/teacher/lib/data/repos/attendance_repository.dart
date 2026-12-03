import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../sync/outbox.dart';
import 'profile_repository.dart';
import 'session_support.dart';
import 'students_repository.dart';

export 'attendance_specs.dart'
    show attendanceSpecs, kMarkAttendance, kViewAttendance;
export 'session_support.dart' show kDateTooFarMessage, SessionDateTooFar;

const kNotACardMessage = 'هذا ليس كارت طالب';

/// A mark or clear for a date later than tomorrow (tenant time).
typedef AttendanceDateTooFar = SessionDateTooFar;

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
  }) : _store = SessionStore(
         table: 'attendance',
         db: db,
         outbox: outbox,
         profile: profile,
         now: now,
         changes: changes,
       );

  final SessionStore _store;

  @override
  Future<String> today() => _store.today();

  Future<List<AttendanceEntry>> _read({
    String? groupId,
    String? date,
    String? studentId,
  }) async => [
    for (final r in await _store.read(
      groupId: groupId,
      date: date,
      studentId: studentId,
    ))
      AttendanceEntry(AttendanceRow.fromJson(r.json), pending: r.pending),
  ];

  @override
  Future<List<AttendanceEntry>> forSession(String groupId, String date) =>
      _read(groupId: groupId, date: date);

  @override
  Stream<List<AttendanceEntry>> watchSession(String groupId, String date) =>
      _store.live(() => _read(groupId: groupId, date: date));

  @override
  Stream<List<AttendanceEntry>> watchStudent(String studentId) =>
      _store.live(() => _read(studentId: studentId));

  @override
  Future<void> mark({
    required String studentId,
    required String groupId,
    required String date,
    required AttendanceStatus status,
    String? notes,
  }) async {
    if (status == AttendanceStatus.unknown) {
      throw ArgumentError.value(status, 'status', 'present, absent or late');
    }
    await _store.mark(
      'attendance.mark',
      studentId: studentId,
      groupId: groupId,
      date: date,
      status: status.wire,
      notes: notes,
    );
  }

  @override
  Future<void> clear({
    required String studentId,
    required String groupId,
    required String date,
  }) => _store.clear(
    'attendance.clear',
    studentId: studentId,
    groupId: groupId,
    date: date,
  );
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
