import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../sync/outbox.dart';
import 'profile_repository.dart';
import 'session_support.dart';

export 'homework_specs.dart' show homeworkSpecs, kMarkHomework, kViewHomework;
export 'session_support.dart' show kDateTooFarMessage, SessionDateTooFar;

/// A mark or clear for a date later than tomorrow (tenant time).
typedef HomeworkDateTooFar = SessionDateTooFar;

/// One homework mark as listed, with whether its latest write is unconfirmed.
class HomeworkEntry {
  const HomeworkEntry(this.row, {required this.pending});

  final HomeworkRow row;
  final bool pending;
}

/// What the homework screens need; widget tests fake it.
abstract interface class HomeworkAccess {
  /// Today (`YYYY-MM-DD`) in the tenant's timezone.
  Future<String> today();

  Future<List<HomeworkEntry>> forSession(String groupId, String date);
  Stream<List<HomeworkEntry>> watchSession(String groupId, String date);

  /// Every mark of one student, newest day first.
  Stream<List<HomeworkEntry>> watchStudent(String studentId);

  Future<void> mark({
    required String studentId,
    required String groupId,
    required String date,
    required HomeworkStatus status,
    String? notes,
  });

  Future<void> clear({
    required String studentId,
    required String groupId,
    required String date,
  });
}

/// Homework: reads the `homework` feed table, writes through the outbox
/// (`homework.mark`, `homework.clear`). The twin of the attendance repository.
class HomeworkRepository implements HomeworkAccess {
  HomeworkRepository({
    required Database db,
    required Outbox outbox,
    ProfileAccess? profile,
    DateTime Function()? now,
    Stream<void>? changes,
  }) : _store = SessionStore(
         table: 'homework',
         db: db,
         outbox: outbox,
         profile: profile,
         now: now,
         changes: changes,
       );

  final SessionStore _store;

  @override
  Future<String> today() => _store.today();

  Future<List<HomeworkEntry>> _read({
    String? groupId,
    String? date,
    String? studentId,
  }) async => [
    for (final r in await _store.read(
      groupId: groupId,
      date: date,
      studentId: studentId,
    ))
      HomeworkEntry(HomeworkRow.fromJson(r.json), pending: r.pending),
  ];

  @override
  Future<List<HomeworkEntry>> forSession(String groupId, String date) =>
      _read(groupId: groupId, date: date);

  @override
  Stream<List<HomeworkEntry>> watchSession(String groupId, String date) =>
      _store.live(() => _read(groupId: groupId, date: date));

  @override
  Stream<List<HomeworkEntry>> watchStudent(String studentId) =>
      _store.live(() => _read(studentId: studentId));

  @override
  Future<void> mark({
    required String studentId,
    required String groupId,
    required String date,
    required HomeworkStatus status,
    String? notes,
  }) async {
    if (status == HomeworkStatus.unknown) {
      throw ArgumentError.value(
        status,
        'status',
        'not_submitted, done, not_done or late',
      );
    }
    await _store.mark(
      'homework.mark',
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
    'homework.clear',
    studentId: studentId,
    groupId: groupId,
    date: date,
  );
}
