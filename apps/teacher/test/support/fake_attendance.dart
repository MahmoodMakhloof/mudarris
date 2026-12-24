import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/repos/attendance_repository.dart';
import 'package:mudarris_teacher/features/attendance/qr_scanner.dart';

AttendanceEntry attendanceEntry(
  String studentId,
  String groupId,
  String date,
  AttendanceStatus status, {
  bool pending = false,
}) => AttendanceEntry(
  AttendanceRow.fromJson({
    'id': 'row-$studentId-$groupId-$date',
    'studentId': studentId,
    'groupId': groupId,
    'date': date,
    'status': status.wire,
    'notes': null,
    'markedBy': null,
  }),
  pending: pending,
);

/// An [AttendanceAccess] over an in-memory list; records every call. The date
/// rule is the real one (at most tomorrow), as in the repository.
class FakeAttendanceAccess implements AttendanceAccess {
  FakeAttendanceAccess({
    this.todayValue = '2026-12-04',
    List<AttendanceEntry>? initial,
  }) : entries = [...?initial];

  String todayValue;
  List<AttendanceEntry> entries;

  /// Who came to another group's class in place of the one shown.
  Map<String, AttendanceRow> madeUp = const {};
  final marked = <(String, String, String, AttendanceStatus)>[];
  final cleared = <(String, String, String)>[];
  final _changes = StreamController<void>.broadcast(sync: true);

  Stream<T> _live<T>(T Function() read) async* {
    yield read();
    await for (final _ in _changes.stream) {
      yield read();
    }
  }

  @override
  Future<String> today() async => todayValue;

  List<AttendanceEntry> _session(String g, String d) => [
    for (final e in entries)
      if (e.row.groupId == g && e.row.date == d) e,
  ];

  @override
  Future<List<AttendanceEntry>> forSession(String groupId, String date) async =>
      _session(groupId, date);

  @override
  Stream<List<AttendanceEntry>> watchSession(String groupId, String date) =>
      _live(() => _session(groupId, date));

  @override
  Stream<List<AttendanceEntry>> watchStudent(String studentId) => _live(
    () => [
      for (final e in entries)
        if (e.row.studentId == studentId) e,
    ]..sort((a, b) => b.row.date.compareTo(a.row.date)),
  );

  @override
  Stream<Map<String, AttendanceRow>> watchMadeUp(String groupId, String date) =>
      _live(() => madeUp);

  @override
  Future<void> mark({
    required String studentId,
    required String groupId,
    required String date,
    required AttendanceStatus status,
    String? notes,
  }) async {
    marked.add((studentId, groupId, date, status));
    entries = [
      for (final e in entries)
        if (!(e.row.studentId == studentId &&
            e.row.groupId == groupId &&
            e.row.date == date))
          e,
      attendanceEntry(studentId, groupId, date, status, pending: true),
    ];
    _changes.add(null);
  }

  @override
  Future<void> clear({
    required String studentId,
    required String groupId,
    required String date,
  }) async {
    cleared.add((studentId, groupId, date));
    entries = [
      for (final e in entries)
        if (!(e.row.studentId == studentId &&
            e.row.groupId == groupId &&
            e.row.date == date))
          e,
    ];
    _changes.add(null);
  }
}

/// A [QrScanner] a test drives by hand; no camera.
class FakeQrScanner implements QrScanner {
  final _codes = StreamController<String>.broadcast();
  bool disposed = false;

  void scan(String payload) => _codes.add(payload);

  @override
  Stream<String> get codes => _codes.stream;

  @override
  Widget preview(BuildContext context) =>
      const SizedBox(key: Key('fakeCamera'), height: 120);

  @override
  Future<void> dispose() async {
    disposed = true;
    await _codes.close();
  }
}
