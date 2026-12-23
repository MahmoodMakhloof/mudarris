import 'dart:async';
import 'dart:convert';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../db/tables.dart';
import '../sync/outbox.dart';
import 'exams_specs.dart';
import 'question_bank_repository.dart' show isPlainNumber;

export 'exams_specs.dart' show examEditable, examSpecs, kExamLockedFields;

/// The exam lifecycle moves the UI offers from [status] (a mirror of `TRANSITIONS`
/// in `apps/api/src/exams/exam.commands.ts`, plus `ready -> finished` for paper).
List<ExamStatus> allowedTransitions(
  ExamStatus status,
  ExamKind kind, {
  bool marksOnly = false,
}) => switch (status) {
  // Marks written by hand have nothing to prepare or run.
  ExamStatus.draft => [ExamStatus.ready, if (marksOnly) ExamStatus.finished],
  ExamStatus.ready => [
    ExamStatus.draft,
    ExamStatus.running,
    if (kind == ExamKind.paper) ExamStatus.finished,
  ],
  ExamStatus.running => const [ExamStatus.paused, ExamStatus.finished],
  ExamStatus.paused => const [ExamStatus.running, ExamStatus.finished],
  ExamStatus.finished => const [ExamStatus.running],
  ExamStatus.deleted || ExamStatus.unknown => const [],
};

/// The staff an essay grader can be picked from: active members only.
List<StaffMember> essayGraderCandidates(List<StaffMember> staff) => [
  for (final m in staff)
    if (m.status == 'active') m,
];

enum RegradeAction {
  setKey('set_key'),
  cancel('cancel'),
  restore('restore');

  const RegradeAction(this.wire);
  final String wire;
}

/// One bank question picked for an exam, in exam order.
class ExamQuestionPick {
  const ExamQuestionPick(this.bankQuestionId, {this.marks, this.bonus = false});

  final String bankQuestionId;

  /// Null keeps the question's own default marks.
  final Marks? marks;
  final bool bonus;
}

/// The settings of an exam (every key of the contract table).
class ExamSettingsDraft {
  const ExamSettingsDraft({
    this.shuffleQuestions = false,
    this.shuffleOptions = false,
    this.allowBack = true,
    this.questionsPerStudent,
    this.essaysPerStudent,
    this.participantStudentIds = const [],
    this.smartStudents = const [],
    this.bonusStudentIds = const [],
    this.showWrongAnswersStudentIds = const [],
    this.essayGraders = const [],
  });

  final bool shuffleQuestions;
  final bool shuffleOptions;
  final bool allowBack;
  final int? questionsPerStudent;
  final int? essaysPerStudent;
  final List<String> participantStudentIds;
  final List<SmartStudent> smartStudents;
  final List<String> bonusStudentIds;
  final List<String> showWrongAnswersStudentIds;
  final List<EssayGrader> essayGraders;
}

class ExamDraft {
  const ExamDraft({
    required this.kind,
    required this.groupId,
    required this.title,
    required this.subject,
    required this.examDate,
    required this.durationMinutes,
    this.term,
    this.paperTotal,
    this.settings = const ExamSettingsDraft(),
  });

  /// `online` or `paper`.
  final String kind;
  final String groupId;
  final String title;
  final String subject;

  /// `term1`, `term2` or null.
  final String? term;

  /// `YYYY-MM-DD`.
  final String examDate;
  final int durationMinutes;

  /// What a paper exam without questions is marked out of; null otherwise.
  final Marks? paperTotal;
  final ExamSettingsDraft settings;
}

/// An exam as listed, with whether its latest write is still unconfirmed.
class ExamEntry {
  const ExamEntry(this.exam, {required this.pending});

  final ExamRow exam;
  final bool pending;
}

/// The exam's status forbids the change (the server would answer `exam_locked`).
class ExamLockedException implements Exception {
  const ExamLockedException(this.message);

  final String message;

  @override
  String toString() => 'ExamLockedException: $message';
}

/// What the exam screens need; widget tests fake it.
abstract interface class ExamsAccess {
  /// Every exam but the deleted ones, newest first.
  Stream<List<ExamEntry>> watchAll();
  Stream<ExamEntry?> watchOne(String id);

  /// The picks last saved on this device, in exam order; null when this device never
  /// saved a set for the exam (the snapshot itself never travels in the feed).
  Future<List<ExamQuestionPick>?> picksOf(String examId);

  /// Whether this device ever sent `exam.regrade` for the exam: its answer-key fixes
  /// are discarded by a new `exam.set_questions` snapshot.
  Future<bool> hasRegradeHistory(String examId);

  Future<String> create(ExamDraft draft);
  Future<void> patch(String id, Map<String, dynamic> fields);
  Future<void> setQuestions(String examId, List<ExamQuestionPick> picks);
  Future<void> setStatus(String examId, ExamStatus status);
  Future<void> delete(String id);
  Future<void> regrade(
    String examId,
    String questionId,
    RegradeAction action, {
    List<int>? correctOptions,
    List<String>? acceptedAnswers,
  });
}

final _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);
final _isoDate = RegExp(r'^\d{4}-\d{2}-\d{2}$');

const _kinds = ['online', 'paper'];
const _terms = ['term1', 'term2'];

/// Exams: reads the `exams` feed table, writes through the outbox (`exam.*`,
/// `entity.delete`). Every payload is checked against the strict server schema
/// before it is enqueued; the repository throws [ArgumentError] for what the schema
/// would refuse and [ExamLockedException] for what the exam's status forbids.
class ExamsRepository implements ExamsAccess {
  ExamsRepository({
    required Database db,
    required Outbox outbox,
    Stream<void>? changes,
  }) : _db = db,
       _outbox = outbox,
       _external = changes;

  final Database _db;
  final Outbox _outbox;
  final Stream<void>? _external;
  final _ticks = StreamController<void>.broadcast(sync: true);

  Stream<T> _watch<T>(Future<T> Function() read) {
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

  ExamEntry _entry(Map<String, Object?> r) {
    final spec = feedTableFor('exams')!;
    return ExamEntry(
      ExamRow.fromJson({'id': r['id'], ...spec.decodeData(r)}),
      pending: r[kPendingColumn] == 1,
    );
  }

  @override
  Stream<List<ExamEntry>> watchAll() => _watch(() async {
    final rows = await _db.query('exams', where: "status != 'deleted'");
    final out = [for (final r in rows) _entry(r)];
    out.sort((a, b) {
      final c = b.exam.createdAt.compareTo(a.exam.createdAt);
      return c != 0 ? c : a.exam.id.compareTo(b.exam.id);
    });
    return out;
  });

  @override
  Stream<ExamEntry?> watchOne(String id) => _watch(() async {
    final rows = await _db.query('exams', where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : _entry(rows.first);
  });

  Future<Map<String, dynamic>?> _stored(String id) async {
    final spec = feedTableFor('exams')!;
    final rows = await _db.query(spec.table, where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : spec.decodeData(rows.first);
  }

  Future<String?> _pref(String key) async {
    final rows = await _db.query(
      LocalTables.localPrefs,
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
    );
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  @override
  Future<List<ExamQuestionPick>?> picksOf(String examId) async {
    final raw = await _pref('$kExamPicksPrefix$examId');
    if (raw == null) return null;
    return [
      for (final p in (jsonDecode(raw) as List).cast<Map<String, dynamic>>())
        ExamQuestionPick(
          p['bankQuestionId']! as String,
          marks: p['marks'] == null ? null : Marks.parse(p['marks']! as String),
          bonus: p['bonus'] == true,
        ),
    ];
  }

  @override
  Future<bool> hasRegradeHistory(String examId) async =>
      await _pref('$kExamRegradedPrefix$examId') != null;

  @override
  Future<String> create(ExamDraft d) async {
    final id = newId();
    final payload = <String, dynamic>{
      'id': id,
      'kind': _oneOf(d.kind, _kinds, 'kind'),
      'groupId': _id(d.groupId, 'groupId'),
      'title': _text(d.title, 'title', 200),
      'subject': _text(d.subject, 'subject', 100),
      'term': d.term == null ? null : _oneOf(d.term, _terms, 'term'),
      'examDate': _date(d.examDate),
      'durationMinutes': _duration(d.durationMinutes),
      if (d.paperTotal != null) 'paperTotal': _paperTotal(d.paperTotal, d.kind),
      'settings': _settings(d.settings),
    };
    await _outbox.enqueue('exam.create', payload);
    _ticks.add(null);
    return id;
  }

  @override
  Future<void> patch(String id, Map<String, dynamic> fields) async {
    if (fields.isEmpty) {
      throw ArgumentError.value(fields, 'fields', 'at least one field');
    }
    final clean = <String, dynamic>{};
    for (final e in fields.entries) {
      final v = e.value;
      clean[e.key] = switch (e.key) {
        'kind' => _oneOf(v, _kinds, 'kind'),
        'groupId' => _id(v, 'groupId'),
        'title' => _text(v, 'title', 200),
        'subject' => _text(v, 'subject', 100),
        'term' => v == null ? null : _oneOf(v, _terms, 'term'),
        'examDate' => _date(v),
        'durationMinutes' => _duration(v),
        'paperTotal' => _paperTotal(v, fields['kind']),
        'shuffleQuestions' => _bool(v, 'shuffleQuestions'),
        'shuffleOptions' => _bool(v, 'shuffleOptions'),
        'allowBack' => _bool(v, 'allowBack'),
        'questionsPerStudent' => _count(v, 'questionsPerStudent', 1),
        'essaysPerStudent' => _count(v, 'essaysPerStudent', 0),
        'participantStudentIds' => _studentIds(v, 'participantStudentIds'),
        'smartStudents' => _smart(v),
        'bonusStudentIds' => _studentIds(v, 'bonusStudentIds'),
        'showWrongAnswersStudentIds' => _studentIds(
          v,
          'showWrongAnswersStudentIds',
        ),
        'essayGraders' => _graders(v),
        _ => throw ArgumentError.value(e.key, 'fields', 'not an exam field'),
      };
    }
    final stored = await _stored(id);
    if (stored != null) {
      if (stored['status'] == 'deleted') {
        throw ArgumentError.value(id, 'id', 'the exam was deleted');
      }
      if (!examEditable(stored['status'] as String?)) {
        for (final k in kExamLockedFields) {
          if (clean.containsKey(k) &&
              canonicalJson(clean[k]) != canonicalJson(stored[k])) {
            throw ExamLockedException(k);
          }
        }
      }
    }
    await _outbox.enqueue('exam.patch', {'id': id, 'fields': clean});
    _ticks.add(null);
  }

  @override
  Future<void> setQuestions(String examId, List<ExamQuestionPick> picks) async {
    _id(examId, 'examId');
    if (picks.length > 300) {
      throw ArgumentError.value(picks.length, 'questions', 'at most 300');
    }
    final seen = <String>{};
    final questions = <Map<String, dynamic>>[];
    for (final p in picks) {
      final qid = _id(p.bankQuestionId, 'bankQuestionId');
      if (!seen.add(qid)) {
        throw ArgumentError.value(qid, 'questions', 'must be distinct');
      }
      final m = p.marks;
      if (m != null && (m.hundredths <= 0 || m.hundredths > 999999)) {
        throw ArgumentError.value(
          m,
          'marks',
          'greater than 0, at most 9999.99',
        );
      }
      questions.add({
        'bankQuestionId': qid,
        if (m != null) 'marks': m.toWire(),
        if (p.bonus) 'bonus': true,
      });
    }
    final stored = await _stored(examId);
    if (stored != null) {
      if (stored['status'] == 'deleted') {
        throw ArgumentError.value(examId, 'examId', 'the exam was deleted');
      }
      if (!examEditable(stored['status'] as String?)) {
        throw const ExamLockedException('questions');
      }
    }
    await _outbox.enqueue('exam.set_questions', {
      'examId': examId,
      'questions': questions,
    });
    _ticks.add(null);
  }

  @override
  Future<void> setStatus(String examId, ExamStatus status) async {
    _id(examId, 'examId');
    final stored = await _stored(examId);
    if (stored != null) {
      final current = ExamStatus.decode(stored['status']);
      if (current == status) return;
      final kind = ExamKind.decode(stored['kind']);
      final marksOnly =
          stored['questionCount'] == 0 && stored['paperTotal'] != null;
      if (!allowedTransitions(
        current,
        kind,
        marksOnly: marksOnly,
      ).contains(status)) {
        throw ArgumentError.value(
          status.wire,
          'status',
          'an exam cannot go from ${current.wire} to ${status.wire}',
        );
      }
    } else if (status == ExamStatus.deleted || status == ExamStatus.unknown) {
      throw ArgumentError.value(status.wire, 'status', 'not a status to set');
    }
    await _outbox.enqueue('exam.set_status', {
      'examId': examId,
      'status': status.wire,
    });
    _ticks.add(null);
  }

  @override
  Future<void> delete(String id) async {
    await _outbox.enqueue('entity.delete', {
      'entity': 'exam',
      'id': _id(id, 'id'),
    });
    _ticks.add(null);
  }

  @override
  Future<void> regrade(
    String examId,
    String questionId,
    RegradeAction action, {
    List<int>? correctOptions,
    List<String>? acceptedAnswers,
  }) async {
    _id(examId, 'examId');
    _id(questionId, 'questionId');
    final keys =
        (correctOptions != null ? 1 : 0) + (acceptedAnswers != null ? 1 : 0);
    if (action == RegradeAction.setKey && keys != 1) {
      throw ArgumentError(
        'set_key needs exactly one of correctOptions, acceptedAnswers',
      );
    }
    if (action != RegradeAction.setKey && keys != 0) {
      throw ArgumentError('${action.wire} takes no answer key');
    }
    final payload = <String, dynamic>{
      'examId': examId,
      'questionId': questionId,
      'action': action.wire,
    };
    if (correctOptions != null) {
      if (correctOptions.isEmpty ||
          correctOptions.length > 6 ||
          correctOptions.any((i) => i < 0 || i > 5) ||
          correctOptions.toSet().length != correctOptions.length) {
        throw ArgumentError.value(
          correctOptions,
          'correctOptions',
          '1..6 distinct options in 0..5',
        );
      }
      payload['correctOptions'] = correctOptions;
    }
    if (acceptedAnswers != null) {
      if (acceptedAnswers.isEmpty ||
          acceptedAnswers.length > 10 ||
          acceptedAnswers.any(
            (a) => a.isEmpty || a.length > 40 || !isPlainNumber(a),
          )) {
        throw ArgumentError.value(
          acceptedAnswers,
          'acceptedAnswers',
          '1..10 plain numbers or fractions',
        );
      }
      payload['acceptedAnswers'] = acceptedAnswers;
    }
    final stored = await _stored(examId);
    if (stored != null && stored['status'] == 'deleted') {
      throw ArgumentError.value(examId, 'examId', 'the exam was deleted');
    }
    await _outbox.enqueue('exam.regrade', payload);
    _ticks.add(null);
  }

  // ---- validation: a mirror of `exam.commands.ts` ------------------------

  static String _id(Object? v, String name) {
    if (v is! String || !_uuid.hasMatch(v)) {
      throw ArgumentError.value(v, name, 'must be a lowercase uuid');
    }
    return v;
  }

  static String _text(Object? v, String name, int max) {
    final s = (v as String? ?? '').trim();
    if (s.isEmpty || s.length > max) {
      throw ArgumentError.value(v, name, '1..$max characters');
    }
    return s;
  }

  static String _oneOf(Object? v, List<String> allowed, String name) {
    if (v is! String || !allowed.contains(v)) {
      throw ArgumentError.value(v, name, 'one of ${allowed.join(', ')}');
    }
    return v;
  }

  static bool _bool(Object? v, String name) {
    if (v is! bool) throw ArgumentError.value(v, name, 'a boolean');
    return v;
  }

  static String _date(Object? v) {
    if (v is! String || !_isoDate.hasMatch(v)) {
      throw ArgumentError.value(v, 'examDate', 'a date like 2026-12-10');
    }
    final y = int.parse(v.substring(0, 4));
    final m = int.parse(v.substring(5, 7));
    final d = int.parse(v.substring(8, 10));
    final parsed = DateTime.utc(y, m, d);
    if (parsed.year != y || parsed.month != m || parsed.day != d) {
      throw ArgumentError.value(v, 'examDate', 'not a real date');
    }
    return v;
  }

  static int _duration(Object? v) {
    if (v is! int || v < 1 || v > 600) {
      throw ArgumentError.value(v, 'durationMinutes', '1..600');
    }
    return v;
  }

  /// A typed total belongs to a paper exam only.
  static String? _paperTotal(Object? v, Object? kind) {
    if (v == null) return null;
    if (v is! Marks ||
        v.hundredths <= 0 ||
        v.hundredths > 999999 ||
        kind == 'online') {
      throw ArgumentError.value(v, 'paperTotal', 'above zero, on paper');
    }
    return v.toWire();
  }

  static int? _count(Object? v, String name, int min) {
    if (v == null) return null;
    if (v is! int || v < min || v > 300) {
      throw ArgumentError.value(v, name, '$min..300 or null');
    }
    return v;
  }

  static List<String> _studentIds(Object? v, String name) {
    final list = (v as List?)?.cast<Object?>();
    if (list == null || list.length > 500) {
      throw ArgumentError.value(v, name, 'at most 500 ids');
    }
    final out = [for (final x in list) _id(x, name)];
    if (out.toSet().length != out.length) {
      throw ArgumentError.value(v, name, 'ids must be distinct');
    }
    return out;
  }

  static List<Map<String, dynamic>> _smart(Object? v) {
    final list = (v as List?)?.cast<Object?>();
    if (list == null || list.length > 200) {
      throw ArgumentError.value(v, 'smartStudents', 'at most 200');
    }
    final out = <Map<String, dynamic>>[];
    for (final x in list) {
      final String id;
      final int? hard;
      if (x is SmartStudent) {
        id = x.studentId;
        hard = x.hardCount;
      } else if (x is Map) {
        id = x['studentId'] as String? ?? '';
        hard = x['hardCount'] as int?;
      } else {
        throw ArgumentError.value(x, 'smartStudents', 'a student entry');
      }
      _id(id, 'smartStudents.studentId');
      out.add({
        'studentId': id,
        if (hard != null) 'hardCount': _count(hard, 'hardCount', 0),
      });
    }
    if ({for (final o in out) o['studentId']}.length != out.length) {
      throw ArgumentError.value(
        v,
        'smartStudents',
        'students must be distinct',
      );
    }
    return out;
  }

  static List<Map<String, dynamic>> _graders(Object? v) {
    final list = (v as List?)?.cast<Object?>();
    if (list == null || list.length > 20) {
      throw ArgumentError.value(v, 'essayGraders', 'at most 20');
    }
    final out = <Map<String, dynamic>>[];
    for (final x in list) {
      final String staff;
      final List<String> questions;
      if (x is EssayGrader) {
        staff = x.staffId;
        questions = x.questionIds;
      } else if (x is Map) {
        staff = x['staffId'] as String? ?? '';
        questions = ((x['questionIds'] as List?) ?? const []).cast<String>();
      } else {
        throw ArgumentError.value(x, 'essayGraders', 'a grader entry');
      }
      _id(staff, 'essayGraders.staffId');
      if (questions.length > 300) {
        throw ArgumentError.value(
          questions.length,
          'questionIds',
          'at most 300',
        );
      }
      for (final q in questions) {
        _id(q, 'questionIds');
      }
      if (questions.toSet().length != questions.length) {
        throw ArgumentError.value(questions, 'questionIds', 'must be distinct');
      }
      out.add({'staffId': staff, 'questionIds': questions});
    }
    if ({for (final o in out) o['staffId']}.length != out.length) {
      throw ArgumentError.value(v, 'essayGraders', 'staff must be distinct');
    }
    return out;
  }

  /// All ten `settings` keys of the contract table.
  static Map<String, dynamic> _settings(ExamSettingsDraft s) => {
    'shuffleQuestions': s.shuffleQuestions,
    'shuffleOptions': s.shuffleOptions,
    'allowBack': s.allowBack,
    'questionsPerStudent': _count(
      s.questionsPerStudent,
      'questionsPerStudent',
      1,
    ),
    'essaysPerStudent': _count(s.essaysPerStudent, 'essaysPerStudent', 0),
    'participantStudentIds': _studentIds(
      s.participantStudentIds,
      'participantStudentIds',
    ),
    'smartStudents': _smart(s.smartStudents),
    'bonusStudentIds': _studentIds(s.bonusStudentIds, 'bonusStudentIds'),
    'showWrongAnswersStudentIds': _studentIds(
      s.showWrongAnswersStudentIds,
      'showWrongAnswersStudentIds',
    ),
    'essayGraders': _graders(s.essayGraders),
  };
}
