import 'dart:async';
import 'dart:convert';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../../data/db/tables.dart';
import '../../../data/sync/outbox.dart';

/// `exam_result.submit.status` (apps/api/src/exams/result.commands.ts).
enum SnapshotStatus {
  inProgress('in_progress'),
  submitted('submitted'),
  timedOut('timed_out'),
  blocked('blocked');

  const SnapshotStatus(this.wire);

  final String wire;
}

/// One answer of a snapshot. [selectedOption] is in the exam's ORIGINAL option
/// order (the server grades against `correctOptions` by original index); the
/// server maps the student's shuffled position back before it gets here.
class Answer {
  const Answer({
    required this.questionId,
    this.selectedOption,
    this.numericAnswer,
    this.textAnswer,
    this.photoIds = const [],
    this.answeredAt,
  });

  final String questionId;
  final int? selectedOption;
  final String? numericAnswer;
  final String? textAnswer;
  final List<String> photoIds;
  final DateTime? answeredAt;

  Map<String, dynamic> toJson() => {
    'questionId': questionId.toLowerCase(),
    'selectedOption': selectedOption,
    'numericAnswer': numericAnswer == null ? null : _cut(numericAnswer!, 40),
    'textAnswer': textAnswer == null ? null : _cut(textAnswer!, 5000),
    // At most 10, distinct (the strict schema refuses duplicates).
    'photoIds': {for (final p in photoIds) p.toLowerCase()}.take(10).toList(),
    'answeredAt': answeredAt == null ? null : clientTs(answeredAt!.toLocal()),
  };
}

/// One "left the exam page" event (`hidden`) or its return (`visible`).
class TabEvent {
  const TabEvent(this.ts, this.event);

  final DateTime ts;

  /// `hidden` or `visible`.
  final String event;
}

String _cut(String s, int max) => s.length <= max ? s : s.substring(0, max);

/// Turns the LAN server's live student state into `exam_result.submit` commands
/// in the outbox. Keeps `revision` per `(exam, student, attempt)`, persisted in
/// `lan_exam_state.data` (a map keyed `<studentId>|<attempt>`, P3-26g), so a
/// restart of the app or the server carries on counting and the server's
/// "highest revision wins" rule holds.
///
/// - `in_progress` snapshots go out at most once per [inProgressInterval] per
///   student and attempt, and only when the answers changed. Each one
///   supersedes the older **unsent** `in_progress` row of the same key; a row
///   that was already sent is never touched.
/// - `submitted`, `timed_out` and `blocked` enqueue (and also replace an older
///   unsent `in_progress` row, which the final snapshot contains), unless they
///   are identical (same status, same answers) to the last final snapshot that
///   was enqueued for the key: then they are a no-op. That fingerprint is kept
///   in `lan_exam_state.data` under `final|<studentId>|<attempt>` and dropped
///   when a non-final snapshot is enqueued, so a repeated or concurrent submit
///   cannot flood the outbox.
/// - Photos live in `answer_photos`; their ids are in `photoIds`, and the
///   `PhotoUploadQueue` holds the command until they are uploaded (Task 13).
class SubmissionSink {
  SubmissionSink({
    required Database db,
    required Outbox outbox,
    DateTime Function()? now,
    this.inProgressInterval = const Duration(seconds: 60),
  }) : _db = db,
       _outbox = outbox,
       _now = now ?? DateTime.now;

  static const submitType = 'exam_result.submit';

  final Database _db;
  final Outbox _outbox;
  final DateTime Function() _now;
  final Duration inProgressInterval;

  /// `examId|studentId|attempt` -> when the last in_progress snapshot was made
  /// and the fingerprint of its answers.
  final Map<String, ({DateTime at, String fingerprint})> _last = {};

  /// Snapshots run one at a time (revision allocation, supersede, enqueue).
  Future<void> _chain = Future.value();

  /// Makes a snapshot. Returns true when a command was enqueued (an
  /// `in_progress` snapshot skipped by the throttle returns false).
  Future<bool> snapshot(
    String examId,
    String studentId,
    int attempt,
    SnapshotStatus status,
    List<Answer> answers, {
    required DateTime startedAt,
    DateTime? submittedAt,
    int? timeTakenSeconds,
    String? blockedReason,
    List<TabEvent> tabSwitches = const [],
  }) {
    final completer = Completer<bool>();
    _chain = _chain.catchError((Object _) {}).then((_) async {
      try {
        completer.complete(
          await _snapshot(
            examId,
            studentId,
            attempt,
            status,
            answers,
            startedAt,
            submittedAt,
            timeTakenSeconds,
            blockedReason,
            tabSwitches,
          ),
        );
      } on Object catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  Future<bool> _snapshot(
    String examId,
    String studentId,
    int attempt,
    SnapshotStatus status,
    List<Answer> answers,
    DateTime startedAt,
    DateTime? submittedAt,
    int? timeTakenSeconds,
    String? blockedReason,
    List<TabEvent> tabSwitches,
  ) async {
    if (attempt < 0 || attempt > 20) {
      throw ArgumentError.value(attempt, 'attempt', '0..20');
    }
    examId = examId.toLowerCase();
    studentId = studentId.toLowerCase();
    final payloadAnswers = [for (final a in answers.take(300)) a.toJson()];
    final key = '$examId|$studentId|$attempt';
    final now = _now();
    final fingerprint = jsonEncode(payloadAnswers);
    if (status == SnapshotStatus.inProgress) {
      final last = _last[key];
      if (last != null &&
          (last.fingerprint == fingerprint ||
              now.difference(last.at) < inProgressInterval)) {
        return false;
      }
    }

    final slot = '$studentId|$attempt';
    final isFinal = status != SnapshotStatus.inProgress;
    final finalFingerprint = '${status.wire}|${_canonical(payloadAnswers)}';
    if (isFinal && await _lastFinal(examId, slot) == finalFingerprint) {
      return false;
    }
    final revision = await _nextRevision(examId, slot);
    final payload = <String, dynamic>{
      'examId': examId,
      'studentId': studentId,
      'attempt': attempt,
      'revision': revision,
      'status': status.wire,
      'answers': payloadAnswers,
      'startedAt': clientTs(startedAt.toLocal()),
      'submittedAt': submittedAt == null
          ? null
          : clientTs(submittedAt.toLocal()),
      'timeTakenSeconds': timeTakenSeconds?.clamp(0, 86400),
      'blockedReason': blockedReason == null ? null : _cut(blockedReason, 300),
      'tabSwitches': [
        for (final t
            in tabSwitches.length > 500
                ? tabSwitches.sublist(tabSwitches.length - 500)
                : tabSwitches)
          {'ts': clientTs(t.ts.toLocal()), 'event': t.event},
      ],
    };

    // The older unsent in_progress row of this key is replaced; a row already
    // sent (sent_at set) is never deleted.
    await _outbox.supersedeUnsent((e) {
      if (e.type != submitType) return false;
      final p = e.payloadMap;
      return p['examId'] == examId &&
          p['studentId'] == studentId &&
          p['attempt'] == attempt &&
          p['status'] == SnapshotStatus.inProgress.wire;
    });
    await _outbox.enqueue(submitType, payload, now: now);
    // Recorded only now, so a failed enqueue leaves the retry free to go out.
    await _setFinal(examId, slot, isFinal ? finalFingerprint : null);
    if (status == SnapshotStatus.inProgress) {
      _last[key] = (at: now, fingerprint: fingerprint);
    } else {
      _last.remove(key);
    }
    return true;
  }

  /// The answers in a stable order, for the final-snapshot fingerprint.
  String _canonical(List<Map<String, dynamic>> answers) {
    final sorted = [...answers]
      ..sort(
        (a, b) =>
            (a['questionId'] as String).compareTo(b['questionId'] as String),
      );
    return jsonEncode(sorted);
  }

  Future<Map<String, dynamic>> _readState(
    DatabaseExecutor tx,
    String examId,
  ) async {
    final rows = await tx.query(
      LocalTables.lanExamState,
      where: 'exam_id = ?',
      whereArgs: [examId],
    );
    final map = <String, dynamic>{};
    if (rows.isNotEmpty && rows.first['data'] != null) {
      try {
        map.addAll(
          (jsonDecode(rows.first['data']! as String) as Map)
              .cast<String, dynamic>(),
        );
      } on Object {
        // Unreadable: counting restarts at 0. The server keeps the highest
        // revision and treats an identical payload as a duplicate.
      }
    }
    return map;
  }

  Future<String?> _lastFinal(String examId, String slot) async =>
      (await _readState(_db, examId))['final|$slot'] as String?;

  /// Sets (or, with null, drops) the final-snapshot fingerprint of [slot], in
  /// one transaction with the revision map it lives in.
  Future<void> _setFinal(String examId, String slot, String? fingerprint) =>
      _db.transaction((tx) async {
        final map = await _readState(tx, examId);
        if (fingerprint == null) {
          if (map.remove('final|$slot') == null) return;
        } else {
          map['final|$slot'] = fingerprint;
        }
        await tx.insert(LocalTables.lanExamState, {
          'exam_id': examId,
          'data': jsonEncode(map),
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      });

  /// `revision` for the next snapshot of [slot] (`<studentId>|<attempt>`):
  /// 0 first, then +1 each, persisted in one transaction.
  Future<int> _nextRevision(String examId, String slot) =>
      _db.transaction((tx) async {
        final map = await _readState(tx, examId);
        final next = ((map[slot] as num?)?.toInt() ?? -1) + 1;
        map[slot] = next;
        await tx.insert(LocalTables.lanExamState, {
          'exam_id': examId,
          'data': jsonEncode(map),
        }, conflictAlgorithm: ConflictAlgorithm.replace);
        return next;
      });
}
