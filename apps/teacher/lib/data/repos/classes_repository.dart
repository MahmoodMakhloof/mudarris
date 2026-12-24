import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../core/tenant_clock.dart';
import '../sync/outbox.dart';
import 'live_table.dart';
import 'profile_repository.dart';
import 'session_support.dart';

export 'classes_specs.dart' show classSpecs, kLogClass, kPlanClass;

/// The longest texts the server takes.
const kMaxTopic = 200;
const kMaxHomeworkText = 1000;
const kMaxPlanNote = 300;

/// How far ahead a class can be changed.
const kMaxPlanDays = 366;

/// What a class was about, or how it is not as the timetable says, with whether the latest write is unconfirmed.
class ClassDayEntry {
  const ClassDayEntry(this.row, {required this.pending});

  final ClassDayRow row;
  final bool pending;
}

/// What the screens about classes need; widget tests fake it.
abstract interface class ClassesAccess {
  /// Today (`YYYY-MM-DD`) in the tenant's timezone.
  Future<String> today();

  /// The day and the minute of it in the tenant's timezone.
  Future<({String date, int minute})> now();

  /// The days of one group with something written or changed, newest first.
  Stream<List<ClassDayEntry>> watchGroup(String groupId);

  /// Of every group, the classes that are not as the timetable says and touch [from] or a later day.
  Stream<List<ClassDayEntry>> watchChanges(String from);

  /// Of every group, the days from [from] to [to] with something written.
  Stream<List<ClassDayEntry>> watchLogs(String from, String to);

  /// What was taught on the day the class was held, and the homework it left. A blank text clears it.
  Future<void> log({
    required String groupId,
    required String date,
    required String topic,
    required String homework,
  });

  /// Cancels, moves or adds a class. [ClassChange.date] is its day in the timetable, or the day of an extra one.
  Future<void> plan(String groupId, ClassChange change);

  /// Puts a day back as the timetable has it.
  Future<void> unplan(String groupId, String date);
}

/// The `class_days` feed table, written through the outbox (`class.log`, `class.plan`).
class ClassesRepository implements ClassesAccess {
  ClassesRepository({
    required Database db,
    required Outbox outbox,
    ProfileAccess? profile,
    DateTime Function()? now,
    Stream<void>? changes,
  }) : _rows = LiveTable(
         table: 'class_days',
         db: db,
         outbox: outbox,
         profile: profile,
         now: now,
         changes: changes,
       );

  final LiveTable _rows;

  @override
  Future<String> today() => _rows.today();

  @override
  Future<({String date, int minute})> now() => _rows.now();

  Future<List<ClassDayEntry>> _read(String where, List<Object?> args) async => [
    for (final r in await _rows.read(where: where, args: args))
      ClassDayEntry(ClassDayRow.fromJson(r.json), pending: r.pending),
  ];

  @override
  Stream<List<ClassDayEntry>> watchGroup(String groupId) =>
      _rows.live(() => _read('group_id = ?', [groupId]));

  @override
  Stream<List<ClassDayEntry>> watchChanges(String from) => _rows.live(
    () => _read('plan IS NOT NULL AND (date >= ? OR new_date >= ?)', [
      from,
      from,
    ]),
  );

  @override
  Stream<List<ClassDayEntry>> watchLogs(String from, String to) => _rows.live(
    () async => [
      for (final e in await _read('date BETWEEN ? AND ?', [from, to]))
        if (e.row.topic != null || e.row.homework != null) e,
    ],
  );

  @override
  Future<void> log({
    required String groupId,
    required String date,
    required String topic,
    required String homework,
  }) async {
    final payload = {
      'groupId': wireId(groupId, 'groupId'),
      'date': wireDate(date),
      'topic': wireText(topic, 'topic', max: kMaxTopic),
      'homework': wireText(homework, 'homework', max: kMaxHomeworkText),
    };
    if (date.compareTo(addDays(await today(), 1)) > 0) {
      throw const SessionDateTooFar();
    }
    await _rows.send('class.log', payload);
  }

  @override
  Future<void> plan(String groupId, ClassChange change) async {
    final moved = change.plan == ClassPlan.moved;
    final timed = moved || change.plan == ClassPlan.extra;
    final time = change.newTime, minutes = change.durationMinutes;
    if (change.plan == ClassPlan.unknown) {
      throw ArgumentError.value(change.plan, 'plan');
    }
    if (timed != (time != null) || moved != (change.newDate != null)) {
      throw ArgumentError(
        'a moved class has a day and an hour, an extra one '
        'an hour, a cancelled one neither',
      );
    }
    if (time != null && !RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch(time)) {
      throw ArgumentError.value(time, 'newTime', 'HH:MM');
    }
    if (minutes != null && (!timed || minutes < 15 || minutes > 480)) {
      throw ArgumentError.value(minutes, 'durationMinutes', '15 to 480');
    }
    final last = addDays(await today(), kMaxPlanDays);
    for (final d in [change.date, ?change.newDate]) {
      if (wireDate(d).compareTo(last) > 0) {
        throw ArgumentError.value(d, 'date', 'at most a year ahead');
      }
    }
    await _rows.send('class.plan', {
      'groupId': wireId(groupId, 'groupId'),
      'date': change.date,
      'plan': change.plan.wire,
      'newDate': ?change.newDate,
      'newTime': ?time,
      'durationMinutes': ?minutes,
      'note': ?wireText(change.note, 'note', max: kMaxPlanNote),
    });
  }

  @override
  Future<void> unplan(String groupId, String date) => _rows.send('class.plan', {
    'groupId': wireId(groupId, 'groupId'),
    'date': wireDate(date),
    'plan': null,
  });
}
