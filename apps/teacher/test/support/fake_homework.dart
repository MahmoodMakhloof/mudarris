import 'dart:async';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/repos/homework_repository.dart';

HomeworkEntry homeworkEntry(
  String studentId,
  String groupId,
  String date,
  HomeworkStatus status, {
  bool pending = false,
}) => HomeworkEntry(
  HomeworkRow.fromJson({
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

/// A [HomeworkAccess] over an in-memory list; records every call.
class FakeHomeworkAccess implements HomeworkAccess {
  FakeHomeworkAccess({
    this.todayValue = '2026-12-04',
    List<HomeworkEntry>? initial,
  }) : entries = [...?initial];

  String todayValue;
  List<HomeworkEntry> entries;
  final marked = <(String, String, String, HomeworkStatus)>[];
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

  List<HomeworkEntry> _session(String g, String d) => [
    for (final e in entries)
      if (e.row.groupId == g && e.row.date == d) e,
  ];

  @override
  Future<List<HomeworkEntry>> forSession(String groupId, String date) async =>
      _session(groupId, date);

  @override
  Stream<List<HomeworkEntry>> watchSession(String groupId, String date) =>
      _live(() => _session(groupId, date));

  @override
  Stream<List<HomeworkEntry>> watchStudent(String studentId) => _live(
    () => [
      for (final e in entries)
        if (e.row.studentId == studentId) e,
    ]..sort((a, b) => b.row.date.compareTo(a.row.date)),
  );

  bool _same(HomeworkEntry e, String s, String g, String d) =>
      e.row.studentId == s && e.row.groupId == g && e.row.date == d;

  @override
  Future<void> mark({
    required String studentId,
    required String groupId,
    required String date,
    required HomeworkStatus status,
    String? notes,
  }) async {
    marked.add((studentId, groupId, date, status));
    entries = [
      for (final e in entries)
        if (!_same(e, studentId, groupId, date)) e,
      homeworkEntry(studentId, groupId, date, status, pending: true),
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
        if (!_same(e, studentId, groupId, date)) e,
    ];
    _changes.add(null);
  }
}
