import 'dart:async';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/core/tenant_clock.dart';
import 'package:mudarris_teacher/data/repos/classes_repository.dart';
import 'package:mudarris_teacher/data/repos/session_support.dart'
    show SessionDateTooFar;

/// One day of a class as the feed has it.
ClassDayEntry classDay(
  String groupId,
  String date, {
  String? topic,
  String? homework,
  ClassPlan? plan,
  String? newDate,
  String? newTime,
  int? minutes,
  String? note,
  bool pending = false,
}) => ClassDayEntry(
  ClassDayRow.fromJson({
    'id': classDayId(groupId, date),
    'groupId': groupId,
    'date': date,
    'topic': topic,
    'homework': homework,
    'plan': plan?.wire,
    'newDate': newDate,
    'newTime': newTime,
    'durationMinutes': minutes,
    'note': note,
    'updatedBy': null,
  }),
  pending: pending,
);

/// A [ClassesAccess] over an in-memory list; records every call.
class FakeClassesAccess implements ClassesAccess {
  FakeClassesAccess({
    this.todayValue = '2026-12-04',
    List<ClassDayEntry>? initial,
  }) : entries = [...?initial];

  String todayValue;

  /// Noon, before the classes of the afternoon.
  int minuteValue = 12 * 60;
  List<ClassDayEntry> entries;
  final logged = <(String, String, String, String)>[];
  final planned = <(String, ClassChange)>[];
  final unplanned = <(String, String)>[];
  final _changes = StreamController<void>.broadcast(sync: true);

  Stream<List<ClassDayEntry>> _live(bool Function(ClassDayRow r) want) async* {
    List<ClassDayEntry> read() => [
      for (final e in entries)
        if (want(e.row)) e,
    ]..sort((a, b) => b.row.date.compareTo(a.row.date));
    yield read();
    await for (final _ in _changes.stream) {
      yield read();
    }
  }

  @override
  Future<String> today() async => todayValue;

  @override
  Future<({String date, int minute})> now() async =>
      (date: todayValue, minute: minuteValue);

  @override
  Stream<List<ClassDayEntry>> watchGroup(String groupId) =>
      _live((r) => r.groupId == groupId);

  @override
  Stream<List<ClassDayEntry>> watchChanges(String from) => _live(
    (r) =>
        r.change != null &&
        (r.date.compareTo(from) >= 0 ||
            (r.change!.newDate ?? '').compareTo(from) >= 0),
  );

  @override
  Stream<List<ClassDayEntry>> watchLogs(String from, String to) => _live(
    (r) =>
        (r.topic != null || r.homework != null) &&
        r.date.compareTo(from) >= 0 &&
        r.date.compareTo(to) <= 0,
  );

  /// The row as the command leaves it: only [change] is new, and one that says nothing goes.
  void _put(String groupId, String date, Map<String, Object?> change) {
    final id = classDayId(groupId, date);
    final old = entries.where((e) => e.row.id == id).firstOrNull;
    final data = {...(old ?? classDay(groupId, date)).row.raw, ...change};
    entries = [
      for (final e in entries)
        if (e.row.id != id) e,
      if ([data['topic'], data['homework'], data['plan']].any((v) => v != null))
        ClassDayEntry(ClassDayRow.fromJson(data), pending: true),
    ];
    _changes.add(null);
  }

  @override
  Future<void> log({
    required String groupId,
    required String date,
    required String topic,
    required String homework,
  }) async {
    if (date.compareTo(addDays(todayValue, 1)) > 0) {
      throw const SessionDateTooFar();
    }
    logged.add((groupId, date, topic, homework));
    _put(groupId, date, {
      'topic': topic.trim().isEmpty ? null : topic.trim(),
      'homework': homework.trim().isEmpty ? null : homework.trim(),
    });
  }

  @override
  Future<void> plan(String groupId, ClassChange change) async {
    planned.add((groupId, change));
    _put(groupId, change.date, {
      'plan': change.plan.wire,
      'newDate': change.newDate,
      'newTime': change.newTime,
      'durationMinutes': change.durationMinutes,
      'note': change.note,
    });
  }

  @override
  Future<void> unplan(String groupId, String date) async {
    unplanned.add((groupId, date));
    _put(groupId, date, {
      for (final k in const [
        'plan',
        'newDate',
        'newTime',
        'durationMinutes',
        'note',
      ])
        k: null,
    });
  }
}
