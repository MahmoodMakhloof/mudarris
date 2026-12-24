import 'dart:async';
import 'dart:convert';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../core/tenant_clock.dart';
import '../db/tables.dart';

/// Why a student needs the teacher's eye.
enum Concern { absent, marks, homework, money }

/// A student who needs a word with the family, and what about.
class FollowUp {
  const FollowUp(
    this.student, {
    this.absentInRow = 0,
    this.homework,
    this.marks,
    this.money,
  });

  final StudentRow student;

  /// Classes missed one after the other up to the last one; 0 when that is not why.
  final int absentInRow;

  /// Homework missed of the last ones.
  final ({int missed, int of})? homework;

  /// The average of the last two exams, and of the ones before them when that is a fall.
  final ({double now, double? before})? marks;

  final ({int months, Money left})? money;

  Set<Concern> get concerns => {
    if (absentInRow > 0) Concern.absent,
    if (marks != null) Concern.marks,
    if (homework != null) Concern.homework,
    if (money != null) Concern.money,
  };

  /// The most pressing first: more reasons, then the longer absence, the lower marks.
  int get weight =>
      concerns.length * 1000 +
      absentInRow * 60 +
      (marks == null ? 0 : (100 - marks!.now).round()) +
      (homework?.missed ?? 0) * 10 +
      (money?.months ?? 0) * 10;

  /// What was known when the teacher dealt with it: anything new brings the student back.
  String get mark => [
    'a$absentInRow',
    'h${homework?.missed ?? 0}',
    'm${marks?.now.round() ?? '-'}',
    'f${money?.months ?? 0}',
  ].join('.');
}

/// One exam in a student's record.
class ExamMark {
  const ExamMark({
    required this.title,
    required this.date,
    required this.percent,
    required this.score,
    required this.of,
  });

  final String title;

  /// `YYYY-MM-DD`.
  final String date;
  final double percent;
  final Marks score;
  final Marks of;
}

/// What happened with a student in one month.
class MonthRecord {
  const MonthRecord({
    this.classes = 0,
    this.absent = 0,
    this.late = 0,
    this.homework = 0,
    this.homeworkMissed = 0,
    this.exams = const [],
  });

  /// Classes with a mark: present, late or absent.
  final int classes;
  final int absent;
  final int late;
  final int homework;
  final int homeworkMissed;

  /// By date.
  final List<ExamMark> exams;

  bool get isEmpty => classes == 0 && homework == 0 && exams.isEmpty;
}

/// What the attention list and the month reports read; widget tests fake it.
abstract interface class FollowUpAccess {
  /// The active students who need attention, the most pressing first, without the ones already dealt with. Only the
  /// [concerns] the reader may see are looked at. [owing] is what each owes past its day.
  Future<List<FollowUp>> needing({
    required String today,
    required Set<Concern> concerns,
    Map<String, ({int months, Money left})> owing = const {},
  });

  /// The teacher spoke to the family: out of the list until something new happens, or two weeks pass.
  Future<void> dealtWith(FollowUp f);

  /// Undoes [dealtWith].
  Future<void> bringBack(String studentId);

  /// After [dealtWith] and [bringBack].
  Stream<void> get changes;

  /// [month] (`YYYY-MM`) of every student who has anything in it. Exams only when the families may see them.
  Future<Map<String, MonthRecord>> month(String month);
}

/// Reads straight from the feed tables of this phone, so both work without internet and cost the server nothing.
class FollowUpRepository implements FollowUpAccess {
  FollowUpRepository({required Database db, DateTime Function()? now})
    : _db = db,
      _now = now ?? DateTime.now;

  final Database _db;
  final DateTime Function() _now;
  final _changes = StreamController<void>.broadcast();

  @override
  Stream<void> get changes => _changes.stream;

  static const _prefix = 'follow_up:';
  static const _quiet = Duration(days: 14);

  /// Two classes missed one after the other. One is an ordinary absence, which has its own message.
  static const absencesInRow = 2;

  /// Three of the last four.
  static const homeworkLast = 4;
  static const homeworkMissed = 3;

  /// The last two exams this far under the ones before, or both under half.
  static const marksFall = 15.0;
  static const marksLow = 50.0;
  static const monthsOwed = 2;

  static String _daysBefore(String day, int days) => addDays(day, -days);

  static double _mean(Iterable<double> v) =>
      v.reduce((a, b) => a + b) / v.length;

  @override
  Future<List<FollowUp>> needing({
    required String today,
    required Set<Concern> concerns,
    Map<String, ({int months, Money left})> owing = const {},
  }) async {
    final spec = feedTableFor('students')!;
    final students = {
      for (final r in await _db.query(
        'students',
        where: "status = 'active' AND deleted_at IS NULL",
      ))
        r['id']! as String: StudentRow.fromJson({
          'id': r['id'],
          ...spec.decodeData(r),
        }),
    };
    if (students.isEmpty) return const [];

    final absences = concerns.contains(Concern.absent)
        ? await _absentInRow(_daysBefore(today, 45), _daysBefore(today, 21))
        : const <String, int>{};
    final homework = concerns.contains(Concern.homework)
        ? await _homework(_daysBefore(today, 45))
        : const <String, ({int missed, int of})>{};
    final marks = concerns.contains(Concern.marks)
        ? await _marks(_daysBefore(today, 150), _daysBefore(today, 45))
        : const <String, ({double now, double? before})>{};
    final done = await _dealtWith();

    final out = <FollowUp>[];
    for (final s in students.values) {
      final owed = concerns.contains(Concern.money) ? owing[s.id] : null;
      final f = FollowUp(
        s,
        absentInRow: absences[s.id] ?? 0,
        homework: homework[s.id],
        marks: marks[s.id],
        money: owed != null && owed.months >= monthsOwed ? owed : null,
      );
      if (f.concerns.isEmpty || done[s.id] == f.mark) continue;
      out.add(f);
    }
    return out..sort((a, b) {
      final w = b.weight - a.weight;
      return w != 0 ? w : a.student.name.compareTo(b.student.name);
    });
  }

  /// Absences in a row up to the last class, counted since [from], for those whose last class was after [recent]. The
  /// database counts: a thousand students' marks never cross to the app.
  Future<Map<String, int>> _absentInRow(String from, String recent) async {
    final rows = await _db.rawQuery(
      '''
      WITH m AS (
        SELECT student_id, date, json_extract(data, '\$.status') AS status,
          ROW_NUMBER() OVER (PARTITION BY student_id ORDER BY date DESC, id) AS n
        FROM attendance WHERE date >= ?
      ), s AS (
        SELECT student_id, MAX(date) AS last, COUNT(*) AS total,
          MIN(CASE WHEN status <> 'absent' THEN n END) AS came
        FROM m GROUP BY student_id
      )
      SELECT student_id, COALESCE(came - 1, total) AS missed FROM s
      WHERE last >= ? AND COALESCE(came - 1, total) >= ?
      ''',
      [from, recent, absencesInRow],
    );
    return {
      for (final r in rows) r['student_id']! as String: r['missed']! as int,
    };
  }

  Future<Map<String, ({int missed, int of})>> _homework(String from) async {
    final rows = await _db.rawQuery(
      '''
      WITH m AS (
        SELECT student_id, json_extract(data, '\$.status') AS status,
          ROW_NUMBER() OVER (PARTITION BY student_id ORDER BY date DESC, id) AS n
        FROM homework WHERE date >= ?
      )
      SELECT student_id, COUNT(*) AS total,
        SUM(status IN ('not_done', 'not_submitted')) AS missed
      FROM m WHERE n <= ? GROUP BY student_id
      HAVING SUM(status IN ('not_done', 'not_submitted')) >= ?
      ''',
      [from, homeworkLast, homeworkMissed],
    );
    return {
      for (final r in rows)
        r['student_id']! as String: (
          missed: r['missed']! as int,
          of: r['total']! as int,
        ),
    };
  }

  static bool _missed(Object? status) =>
      status == 'not_done' || status == 'not_submitted';

  /// Every result that can be told, oldest exam first.
  Future<List<Map<String, Object?>>> _results(String from, String to) =>
      _db.rawQuery(
        '''
        SELECT r.student_id, r.exam_id,
          json_extract(r.data, '\$.percentage') AS percentage,
          json_extract(r.data, '\$.effectiveScore') AS score,
          json_extract(r.data, '\$.totalMarks') AS total,
          json_extract(r.data, '\$.familyVisible') AS visible,
          json_extract(e.data, '\$.title') AS title,
          json_extract(e.data, '\$.status') AS exam_status,
          json_extract(e.data, '\$.examDate') AS exam_date
        FROM exam_results r JOIN exams e ON e.id = r.exam_id
        WHERE json_extract(e.data, '\$.examDate') BETWEEN ? AND ?
          AND json_extract(r.data, '\$.status') IS NOT NULL
          AND json_extract(r.data, '\$.status') <> 'in_progress'
          AND json_extract(r.data, '\$.essayState') <> 'pending'
        ORDER BY exam_date, r.exam_id
        ''',
        [from, to],
      );

  Future<Map<String, ({double now, double? before})>> _marks(
    String from,
    String recent,
  ) async {
    final all = <String, List<double>>{};
    final last = <String, String>{};
    for (final r in await _results(from, '9999-12-31')) {
      final percent = double.tryParse('${r['percentage']}');
      if (percent == null) continue;
      final s = r['student_id']! as String;
      all.putIfAbsent(s, () => []).add(percent);
      last[s] = '${r['exam_date']}';
    }
    final out = <String, ({double now, double? before})>{};
    for (final MapEntry(key: s, value: l) in all.entries) {
      if (l.length < 2 || last[s]!.compareTo(recent) < 0) continue;
      final now = _mean(l.sublist(l.length - 2));
      final earlier = l.sublist(0, l.length - 2);
      final before = earlier.length < 2
          ? null
          : _mean(
              earlier.length > 4
                  ? earlier.sublist(earlier.length - 4)
                  : earlier,
            );
      final fell = before != null && before - now >= marksFall;
      final low = l[l.length - 1] < marksLow && l[l.length - 2] < marksLow;
      if (fell || low) out[s] = (now: now, before: fell ? before : null);
    }
    return out;
  }

  Future<Map<String, String>> _dealtWith() async {
    final out = <String, String>{};
    final now = _now().toUtc();
    for (final r in await _db.query(
      LocalTables.localPrefs,
      columns: ['key', 'value'],
      where: 'key LIKE ?',
      whereArgs: ['$_prefix%'],
    )) {
      final j = jsonDecode(r['value']! as String) as Map;
      final at = DateTime.tryParse('${j['at']}');
      if (at == null || now.difference(at) > _quiet) continue;
      out[(r['key']! as String).substring(_prefix.length)] = '${j['mark']}';
    }
    return out;
  }

  @override
  Future<void> dealtWith(FollowUp f) async {
    await _db.insert(LocalTables.localPrefs, {
      'key': '$_prefix${f.student.id}',
      'value': jsonEncode({
        'mark': f.mark,
        'at': _now().toUtc().toIso8601String(),
      }),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    _changes.add(null);
  }

  @override
  Future<void> bringBack(String studentId) async {
    await _db.delete(
      LocalTables.localPrefs,
      where: 'key = ?',
      whereArgs: ['$_prefix$studentId'],
    );
    _changes.add(null);
  }

  @override
  Future<Map<String, MonthRecord>> month(String month) async {
    final from = '$month-01', to = '$month-31';
    Future<Map<String, Map<String, int>>> count(String table) async {
      final out = <String, Map<String, int>>{};
      for (final r in await _db.rawQuery(
        '''
        SELECT student_id, json_extract(data, '\$.status') AS status, COUNT(*) AS n
        FROM $table WHERE date BETWEEN ? AND ? GROUP BY student_id, status
        ''',
        [from, to],
      )) {
        (out[r['student_id']! as String] ??= {})['${r['status']}'] =
            r['n']! as int;
      }
      return out;
    }

    final attendance = await count('attendance');
    final homework = await count('homework');
    final exams = <String, List<ExamMark>>{};
    for (final r in await _results(from, to)) {
      // A mark the family cannot see in their app yet is not told here either.
      if (r['visible'] != 1 && r['exam_status'] != 'finished') continue;
      final percent = double.tryParse('${r['percentage']}');
      if (percent == null) continue;
      (exams[r['student_id']! as String] ??= []).add(
        ExamMark(
          title: '${r['title']}',
          date: '${r['exam_date']}',
          percent: percent,
          score: Marks.parse('${r['score']}'),
          of: Marks.parse('${r['total']}'),
        ),
      );
    }
    int sum(Map<String, int>? m, [bool Function(String)? where]) =>
        (m ?? const {}).entries
            .where((e) => where == null || where(e.key))
            .fold(0, (t, e) => t + e.value);
    return {
      for (final s in {...attendance.keys, ...homework.keys, ...exams.keys})
        s: MonthRecord(
          classes: sum(attendance[s]),
          absent: sum(attendance[s], (k) => k == 'absent'),
          late: sum(attendance[s], (k) => k == 'late'),
          homework: sum(homework[s]),
          homeworkMissed: sum(homework[s], _missed),
          exams: exams[s] ?? const [],
        ),
    };
  }
}
