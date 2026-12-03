import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../core/egypt_defaults.dart';
import '../db/tables.dart';
import '../sync/outbox.dart';
import 'question_bank_specs.dart';

export 'question_bank_specs.dart' show questionBankSpecs;

/// The server's bank image limit (`UPLOAD_LIMITS.bankImage`).
const kBankImageMaxBytes = 2097152;

/// The longest side of an uploaded bank image.
const kBankImageMaxSide = 1600;

/// The first JPEG quality tried.
const kBankImageQuality = 80;

final _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);
final _decimal = RegExp(r'^-?\d+(\.\d+)?$');
final _fraction = RegExp(r'^-?\d+/\d+$');

const _types = ['mcq', 'numeric', 'essay'];
const _difficulties = ['easy', 'medium', 'hard'];

/// Whether [s] is a plain number or fraction the server accepts as a numeric
/// answer (`normalizeNumeric` in `apps/api/src/exams/numeric-answer.ts`): Arabic
/// and Persian digits, `٫` or `,` as the decimal separator, `−` as minus.
bool isPlainNumber(String s) {
  final t = normalizeDigits(
    s.trim(),
  ).replaceAll(RegExp('[٫,]'), '.').replaceAll('−', '-');
  if (_decimal.hasMatch(t)) return true;
  if (_fraction.hasMatch(t)) {
    final den = BigInt.parse(t.split('/')[1]);
    return den != BigInt.zero;
  }
  return false;
}

/// What `lesson.create` carries. The repository throws [ArgumentError] for what the
/// strict schema refuses.
class LessonDraft {
  const LessonDraft({
    required this.subject,
    required this.stage,
    required this.name,
    this.gradeYear,
    this.term,
    this.sortOrder,
  });

  final String subject;
  final String stage;
  final String name;
  final String? gradeYear;
  final String? term;
  final int? sortOrder;

  LessonDraft copyWith({String? subject, String? name}) => LessonDraft(
    subject: subject ?? this.subject,
    stage: stage,
    name: name ?? this.name,
    gradeYear: gradeYear,
    term: term,
    sortOrder: sortOrder,
  );
}

/// What `question.create` carries (the contract fields). `optionCount` defaults to
/// the number of [options]; options left empty are not sent (a question whose
/// choices are printed in its image).
class QuestionDraft {
  const QuestionDraft({
    required this.subject,
    required this.stage,
    required this.type,
    required this.difficulty,
    this.gradeYear,
    this.term,
    this.lessonId,
    this.text,
    this.imageId,
    this.optionCount,
    this.options,
    this.optionsInImage = false,
    this.correctOptions,
    this.acceptedAnswers,
    this.explanation,
    this.explanationImageId,
    this.tags,
    this.defaultMarks,
  });

  final String subject;
  final String stage;

  /// `mcq`, `numeric` or `essay`.
  final String type;

  /// `easy`, `medium` or `hard`.
  final String difficulty;
  final String? gradeYear;
  final String? term;
  final String? lessonId;
  final String? text;
  final String? imageId;
  final int? optionCount;
  final List<String>? options;
  final bool optionsInImage;

  /// MCQ answer key; the first entry is the primary answer.
  final List<int>? correctOptions;

  /// Numeric answer key, as typed.
  final List<String>? acceptedAnswers;
  final String? explanation;
  final String? explanationImageId;
  final List<String>? tags;
  final Marks? defaultMarks;

  QuestionDraft copyWith({
    String? subject,
    String? gradeYear,
    String? difficulty,
    String? type,
    String? imageId,
    int? optionCount,
    Marks? defaultMarks,
    List<String>? tags,
    String? explanation,
    List<String>? acceptedAnswers,
    List<int>? correctOptions,
  }) => QuestionDraft(
    subject: subject ?? this.subject,
    stage: stage,
    type: type ?? this.type,
    difficulty: difficulty ?? this.difficulty,
    gradeYear: gradeYear ?? this.gradeYear,
    term: term,
    lessonId: lessonId,
    text: text,
    imageId: imageId ?? this.imageId,
    optionCount: optionCount ?? this.optionCount,
    options: options,
    optionsInImage: optionsInImage,
    correctOptions: correctOptions ?? this.correctOptions,
    acceptedAnswers: acceptedAnswers ?? this.acceptedAnswers,
    explanation: explanation ?? this.explanation,
    explanationImageId: explanationImageId,
    tags: tags ?? this.tags,
    defaultMarks: defaultMarks ?? this.defaultMarks,
  );
}

/// A lesson as listed, with whether its latest write is still unconfirmed.
class LessonEntry {
  const LessonEntry(this.lesson, {required this.pending});

  final LessonRow lesson;
  final bool pending;
}

/// A bank question as listed (with its answer key), pending or confirmed.
class QuestionEntry {
  const QuestionEntry(this.question, {required this.pending});

  final QuestionRow question;
  final bool pending;
}

/// What the question bank screens need; widget tests fake it.
abstract interface class QuestionBankAccess {
  Stream<List<LessonEntry>> watchLessons();

  /// The live (not deleted) questions, of [lessonId] when given.
  Stream<List<QuestionEntry>> watchQuestions({String? lessonId});
  Future<String> createLesson(LessonDraft draft);
  Future<void> patchLesson(String id, Map<String, dynamic> fields);
  Future<void> deleteLesson(String id);
  Future<String> createQuestion(QuestionDraft draft);
  Future<void> patchQuestion(String id, Map<String, dynamic> fields);
  Future<void> deleteQuestion(String id);

  /// Online: re-encodes, uploads and returns the new image id.
  Future<String> uploadImage(Uint8List bytes, String contentType);
}

/// The signed upload URLs of bank images (`ExamFilesApi.bankImageUploadUrls`).
abstract interface class BankImageUrlSource {
  Future<List<BankImageUploadUrl>> bankImageUploadUrls(
    List<BankImageUpload> items,
  );
}

class ExamFilesBankUrls implements BankImageUrlSource {
  const ExamFilesBankUrls(this._api);

  final ExamFilesApi _api;

  @override
  Future<List<BankImageUploadUrl>> bankImageUploadUrls(
    List<BankImageUpload> items,
  ) => _api.bankImageUploadUrls(items);
}

/// A bank image could not be prepared or uploaded.
class BankImageException implements Exception {
  const BankImageException(this.message);

  final String message;

  @override
  String toString() => 'BankImageException: $message';
}

/// Re-encodes [bytes] as a JPEG for the bank: orientation applied, longest side at
/// most [maxSide], first at [quality], then stepping the quality down (and, when
/// even the lowest quality is too big, the size by a quarter) until it is at most
/// [maxBytes]. Throws [BankImageException] for a file that is not an image or
/// never fits.
Uint8List downscaleBankImage(
  Uint8List bytes, {
  int maxBytes = kBankImageMaxBytes,
  int maxSide = kBankImageMaxSide,
  int quality = kBankImageQuality,
}) {
  img.Image? decoded;
  try {
    decoded = img.decodeImage(bytes);
  } on Object {
    decoded = null;
  }
  if (decoded == null) {
    throw const BankImageException('unreadable image');
  }
  var image = img.bakeOrientation(decoded);
  if (image.hasAlpha) {
    final flat = img.Image(width: image.width, height: image.height);
    img.fill(flat, color: img.ColorRgb8(255, 255, 255));
    img.compositeImage(flat, image);
    image = flat;
  }
  image = _fit(image, maxSide);
  for (var shrink = 0; shrink < 5; shrink++) {
    for (var q = quality; q >= 20; q -= 10) {
      final out = Uint8List.fromList(img.encodeJpg(image, quality: q));
      if (out.length <= maxBytes) return out;
    }
    image = _fit(image, (max(image.width, image.height) * 0.75).round());
  }
  throw const BankImageException('image too large');
}

img.Image _fit(img.Image image, int maxSide) {
  final longest = max(image.width, image.height);
  if (longest <= maxSide) return image;
  return img.copyResize(
    image,
    width: image.width >= image.height ? maxSide : null,
    height: image.height > image.width ? maxSide : null,
    interpolation: img.Interpolation.average,
  );
}

Uint8List _downscaleDefault(Uint8List bytes) => downscaleBankImage(bytes);

/// Lessons and the question bank: reads the `lessons` and `question_bank` feed
/// tables, writes through the outbox (`lesson.*`, `question.*`, `entity.delete`).
/// Image upload is online only.
class QuestionBankRepository implements QuestionBankAccess {
  QuestionBankRepository({
    required Database db,
    required Outbox outbox,
    Stream<void>? changes,
    BankImageUrlSource? imageUrls,
    http.Client? putClient,
  }) : _db = db,
       _outbox = outbox,
       _external = changes,
       _urls = imageUrls,
       _put = putClient;

  final Database _db;
  final Outbox _outbox;
  final Stream<void>? _external;
  final BankImageUrlSource? _urls;
  final http.Client? _put;
  final _ticks = StreamController<void>.broadcast(sync: true);

  Stream<List<T>> _watch<T>(Future<List<T>> Function() read) {
    late StreamController<List<T>> out;
    StreamSubscription<void>? own;
    StreamSubscription<void>? ext;
    Future<void> emit() async {
      try {
        final l = await read();
        if (!out.isClosed) out.add(l);
      } on Object catch (e) {
        if (!out.isClosed) out.addError(e);
      }
    }

    out = StreamController<List<T>>(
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
  Stream<List<LessonEntry>> watchLessons() => _watch(() async {
    final spec = feedTableFor('lessons')!;
    final rows = await _db.query(spec.table);
    final out = [
      for (final r in rows)
        LessonEntry(
          LessonRow.fromJson({'id': r['id'], ...spec.decodeData(r)}),
          pending: r[kPendingColumn] == 1,
        ),
    ];
    out.sort((a, b) {
      final c = a.lesson.sortOrder.compareTo(b.lesson.sortOrder);
      return c != 0 ? c : a.lesson.name.compareTo(b.lesson.name);
    });
    return out;
  });

  @override
  Stream<List<QuestionEntry>> watchQuestions({String? lessonId}) =>
      _watch(() async {
        final spec = feedTableFor('question_bank')!;
        final rows = await _db.query(
          spec.table,
          where: lessonId == null
              ? 'deleted_at IS NULL'
              : 'deleted_at IS NULL AND lesson_id = ?',
          whereArgs: lessonId == null ? null : [lessonId],
        );
        final out = [
          for (final r in rows)
            QuestionEntry(
              QuestionRow.fromJson({'id': r['id'], ...spec.decodeData(r)}),
              pending: r[kPendingColumn] == 1,
            ),
        ];
        out.sort((a, b) {
          final c = b.question.updatedAt.compareTo(a.question.updatedAt);
          return c != 0 ? c : a.question.id.compareTo(b.question.id);
        });
        return out;
      });

  // ---- lessons ----------------------------------------------------------

  @override
  Future<String> createLesson(LessonDraft d) async {
    final id = newId();
    final stage = _stage(d.stage);
    final payload = <String, dynamic>{
      'id': id,
      'subject': _text(d.subject, 'subject', 100),
      'stage': stage,
      'name': _text(d.name, 'name', 200),
      if (d.gradeYear != null) 'gradeYear': _grade(d.gradeYear, stage),
      if (d.term != null) 'term': _term(d.term),
      if (d.sortOrder != null) 'sortOrder': _sortOrder(d.sortOrder),
    };
    await _outbox.enqueue('lesson.create', payload);
    _ticks.add(null);
    return id;
  }

  @override
  Future<void> patchLesson(String id, Map<String, dynamic> fields) async {
    if (fields.isEmpty) {
      throw ArgumentError.value(fields, 'fields', 'at least one field');
    }
    final clean = <String, dynamic>{};
    for (final e in fields.entries) {
      clean[e.key] = switch (e.key) {
        'subject' => _text(e.value, 'subject', 100),
        'stage' => _stage(e.value),
        'gradeYear' => e.value == null ? null : _gradeKey(e.value),
        'term' => e.value == null ? null : _term(e.value),
        'name' => _text(e.value, 'name', 200),
        'sortOrder' => _sortOrder(e.value),
        _ => throw ArgumentError.value(e.key, 'fields', 'not a lesson field'),
      };
    }
    final stored = await _stored('lessons', await resolveLessonAlias(_db, id));
    if (stored != null) {
      final next = {...stored, ...clean};
      _grade(next['gradeYear'] as String?, next['stage']! as String);
    }
    await _outbox.enqueue('lesson.patch', {'id': id, 'fields': clean});
    _ticks.add(null);
  }

  @override
  Future<void> deleteLesson(String id) async {
    await _outbox.enqueue('entity.delete', {'entity': 'lesson', 'id': id});
    _ticks.add(null);
  }

  // ---- questions --------------------------------------------------------

  @override
  Future<String> createQuestion(QuestionDraft d) async {
    final id = newId();
    final payload = <String, dynamic>{
      'id': id,
      'subject': _text(d.subject, 'subject', 100),
      'stage': _stage(d.stage),
      'type': _oneOf(d.type, _types, 'type'),
      'difficulty': _oneOf(d.difficulty, _difficulties, 'difficulty'),
    };
    void put(String key, Object? value) {
      if (value != null) payload[key] = value;
    }

    put('gradeYear', _grade(d.gradeYear, d.stage));
    put('term', d.term == null ? null : _term(d.term));
    put('lessonId', d.lessonId == null ? null : _id(d.lessonId, 'lessonId'));
    put('text', _bounded(d.text, 'text', 5000));
    put('imageId', d.imageId == null ? null : _id(d.imageId, 'imageId'));
    final options = d.options == null || d.options!.isEmpty
        ? null
        : _options(d.options!);
    put('options', options);
    final count = d.optionCount ?? options?.length;
    put('optionCount', count == null ? null : _optionCount(count));
    if (d.optionsInImage) payload['optionsInImage'] = true;
    put(
      'correctOptions',
      d.correctOptions == null ? null : _correct(d.correctOptions!),
    );
    put(
      'acceptedAnswers',
      d.acceptedAnswers == null ? null : _accepted(d.acceptedAnswers!),
    );
    put('explanation', _bounded(d.explanation, 'explanation', 5000));
    put(
      'explanationImageId',
      d.explanationImageId == null
          ? null
          : _id(d.explanationImageId, 'explanationImageId'),
    );
    put('tags', d.tags == null ? null : _tags(d.tags!));
    put('defaultMarks', d.defaultMarks == null ? null : _marks(d.defaultMarks));
    _coherent(payload);
    await _outbox.enqueue('question.create', payload);
    _ticks.add(null);
    return id;
  }

  /// Enqueues `question.patch`. [fields] takes the contract keys; `null` clears a
  /// nullable field. The merged question must stay coherent (type vs option and
  /// answer fields), checked against the stored row like the server does.
  @override
  Future<void> patchQuestion(String id, Map<String, dynamic> fields) async {
    if (fields.isEmpty) {
      throw ArgumentError.value(fields, 'fields', 'at least one field');
    }
    final clean = <String, dynamic>{};
    for (final e in fields.entries) {
      final v = e.value;
      clean[e.key] = switch (e.key) {
        'subject' => _text(v, 'subject', 100),
        'stage' => _stage(v),
        'type' => _oneOf(v, _types, 'type'),
        'difficulty' => _oneOf(v, _difficulties, 'difficulty'),
        'gradeYear' => v == null ? null : _gradeKey(v),
        'term' => v == null ? null : _term(v),
        'lessonId' => v == null ? null : _id(v, 'lessonId'),
        'text' => v == null ? null : _required(v, 'text', 5000),
        'textAr' => v == null ? null : _required(v, 'textAr', 5000),
        'imageId' => v == null ? null : _id(v, 'imageId'),
        'optionCount' => v == null ? null : _optionCount(v),
        'options' => v == null ? null : _options((v as List).cast<String>()),
        'optionsAr' =>
          v == null ? null : _options((v as List).cast<String>(), 'optionsAr'),
        'optionsInImage' => _bool(v, 'optionsInImage'),
        'correctOptions' =>
          v == null ? null : _correct((v as List).cast<int>()),
        'acceptedAnswers' =>
          v == null ? null : _accepted((v as List).cast<String>()),
        'explanation' => v == null ? null : _required(v, 'explanation', 5000),
        'explanationImageId' => v == null ? null : _id(v, 'explanationImageId'),
        'tags' => _tags((v as List).cast<String>()),
        'defaultMarks' => _marks(v),
        _ => throw ArgumentError.value(e.key, 'fields', 'not a question field'),
      };
    }
    final stored = await _stored('question_bank', id);
    if (stored != null) _coherent({...stored, ...clean});
    await _outbox.enqueue('question.patch', {'id': id, 'fields': clean});
    _ticks.add(null);
  }

  @override
  Future<void> deleteQuestion(String id) async {
    await _outbox.enqueue('entity.delete', {'entity': 'question', 'id': id});
    _ticks.add(null);
  }

  // ---- images -----------------------------------------------------------

  /// Re-encodes [bytes] (any image the app can decode; [contentType] is the
  /// original's and is not sent) as a JPEG of at most 2 097 152 bytes, longest side
  /// 1600 px, asks for a signed URL and PUTs with exactly the returned headers.
  /// Online only: throws [BankImageException] when anything fails.
  @override
  Future<String> uploadImage(Uint8List bytes, String contentType) async {
    final urls = _urls;
    final client = _put;
    if (urls == null || client == null) {
      throw const BankImageException('upload is not available');
    }
    final Uint8List jpeg;
    try {
      jpeg = await compute(_downscaleDefault, bytes);
    } on BankImageException {
      rethrow;
    } on Object {
      throw const BankImageException('unreadable image');
    }
    final id = newId();
    try {
      final signed = await urls.bankImageUploadUrls([
        BankImageUpload(
          imageId: id,
          contentType: 'image/jpeg',
          bytes: jpeg.length,
        ),
      ]);
      final hit = signed.where((u) => u.imageId == id);
      if (hit.isEmpty) throw const BankImageException('no upload url');
      final u = hit.first;
      final req = http.Request('PUT', Uri.parse(u.url))
        ..headers.addAll(u.headers)
        ..bodyBytes = jpeg;
      final res = await http.Response.fromStream(await client.send(req));
      if (res.statusCode < 200 || res.statusCode > 299) {
        throw BankImageException('upload refused (${res.statusCode})');
      }
    } on BankImageException {
      rethrow;
    } on ApiException {
      throw const BankImageException('upload url refused');
    } on NetworkException {
      throw const BankImageException('offline');
    } on http.ClientException {
      throw const BankImageException('offline');
    }
    return id;
  }

  // ---- helpers ----------------------------------------------------------

  Future<Map<String, dynamic>?> _stored(String entity, String id) async {
    final spec = feedTableFor(entity)!;
    final rows = await _db.query(spec.table, where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : spec.decodeData(rows.first);
  }

  // Client-side mirror of `lesson.commands.ts` and `question.commands.ts`.

  static String _text(Object? v, String name, int max) {
    final s = (v as String? ?? '').trim();
    if (s.isEmpty || s.length > max) {
      throw ArgumentError.value(v, name, '1..$max characters');
    }
    return s;
  }

  /// Optional text: blank is "none"; over [max] is refused.
  static String? _bounded(String? v, String name, int max) {
    final s = v?.trim();
    if (s == null || s.isEmpty) return null;
    if (s.length > max) throw ArgumentError.value(v, name, 'at most $max');
    return s;
  }

  static String _required(Object? v, String name, int max) {
    final s = v is String ? v.trim() : '';
    if (s.isEmpty || s.length > max) {
      throw ArgumentError.value(v, name, '1..$max characters');
    }
    return s;
  }

  static String _oneOf(Object? v, List<String> allowed, String name) {
    if (v is! String || !allowed.contains(v)) {
      throw ArgumentError.value(v, name, 'one of $allowed');
    }
    return v;
  }

  static String _stage(Object? v) => _oneOf(v, EgyptDefaults.stages, 'stage');

  static String _gradeKey(Object? v) {
    if (v is! String || !EgyptDefaults.grades.containsKey(v)) {
      throw ArgumentError.value(v, 'gradeYear', 'unknown grade');
    }
    return v;
  }

  /// A grade that belongs to [stage]; null stays null.
  static String? _grade(String? grade, String stage) {
    if (grade == null) return null;
    _gradeKey(grade);
    if (!grade.endsWith('_$stage')) {
      throw ArgumentError.value(grade, 'gradeYear', 'does not belong to stage');
    }
    return grade;
  }

  static String _term(Object? v) =>
      _oneOf(v, EgyptDefaults.terms.keys.toList(), 'term');

  static int _sortOrder(Object? v) {
    if (v is! int || v < 0 || v > 100000) {
      throw ArgumentError.value(v, 'sortOrder', '0..100000');
    }
    return v;
  }

  static String _id(Object? v, String name) {
    if (v is! String || !_uuid.hasMatch(v)) {
      throw ArgumentError.value(v, name, 'a lowercase uuid');
    }
    return v;
  }

  static bool _bool(Object? v, String name) {
    if (v is! bool) throw ArgumentError.value(v, name, 'a boolean');
    return v;
  }

  static int _optionCount(Object? v) {
    if (v is! int || v < 2 || v > 6) {
      throw ArgumentError.value(v, 'optionCount', '2..6');
    }
    return v;
  }

  static List<String> _options(List<String> v, [String name = 'options']) {
    if (v.length > 6 || v.any((o) => o.length > 500)) {
      throw ArgumentError.value(v.length, name, 'at most 6, each up to 500');
    }
    return v;
  }

  static List<int> _correct(List<int> v) {
    if (v.isEmpty || v.length > 6 || v.any((i) => i < 0 || i > 5)) {
      throw ArgumentError.value(v, 'correctOptions', '1..6 entries of 0..5');
    }
    return v;
  }

  static List<String> _accepted(List<String> v) {
    final out = [for (final a in v) a.trim()];
    if (out.isEmpty ||
        out.length > 10 ||
        out.any((a) => a.isEmpty || a.length > 40)) {
      throw ArgumentError.value(v, 'acceptedAnswers', '1..10 answers of 1..40');
    }
    return out;
  }

  static List<String> _tags(List<String> v) {
    final out = [for (final t in v) t.trim()];
    if (out.length > 20 || out.any((t) => t.isEmpty || t.length > 40)) {
      throw ArgumentError.value(v, 'tags', 'at most 20, each 1..40');
    }
    return out;
  }

  static String _marks(Object? v) {
    if (v is! Marks || v.hundredths <= 0 || v.hundredths > 999999) {
      throw ArgumentError.value(v, 'defaultMarks', '0.01..9999.99');
    }
    return v.toWire();
  }

  /// `questionProblem` of the server: type coherence of a whole question (a payload
  /// or a stored row with the patch merged in). Throws [ArgumentError].
  static void _coherent(Map<String, dynamic> q) {
    final p = _problem(q);
    if (p != null) throw ArgumentError.value(q['type'], 'question', p);
  }

  static String? _problem(Map<String, dynamic> q) {
    final stage = q['stage'] as String;
    final grade = q['gradeYear'] as String?;
    if (grade != null && !grade.endsWith('_$stage')) {
      return 'gradeYear does not belong to stage';
    }
    if (q['text'] == null && q['textAr'] == null && q['imageId'] == null) {
      return 'a question needs text, textAr or an image';
    }
    final inImage = q['optionsInImage'] as bool? ?? false;
    final options = (q['options'] as List?)?.cast<String>();
    final optionsAr = q['optionsAr'] as List?;
    final correct = (q['correctOptions'] as List?)?.cast<int>();
    final accepted = (q['acceptedAnswers'] as List?)?.cast<String>();
    final n = q['optionCount'] as int?;
    final type = q['type'];
    if (type == 'mcq') {
      if (n == null) return 'optionCount is required for an mcq';
      if (correct == null || correct.isEmpty || correct.length > n) {
        return 'correctOptions must hold 1..optionCount entries';
      }
      if (correct.toSet().length != correct.length) {
        return 'correctOptions must be distinct';
      }
      if (correct.any((i) => i < 0 || i >= n)) {
        return 'correctOptions out of range';
      }
      if (options == null) {
        if (!inImage) return 'options are required unless optionsInImage';
      } else {
        if (options.length != n) {
          return 'options must have exactly optionCount entries';
        }
        if (!inImage && options.any((o) => o.isEmpty)) {
          return 'an empty option needs optionsInImage';
        }
      }
      if (optionsAr != null && optionsAr.length != n) {
        return 'optionsAr must have exactly optionCount entries';
      }
      if (accepted != null) return 'acceptedAnswers only applies to numeric';
      return null;
    }
    if (n != null ||
        options != null ||
        optionsAr != null ||
        correct != null ||
        inImage) {
      return 'option fields only apply to mcq questions';
    }
    if (type == 'numeric') {
      if (accepted == null) return 'acceptedAnswers is required for numeric';
      if (accepted.any((a) => !isPlainNumber(a))) {
        return 'acceptedAnswers must be plain numbers or fractions';
      }
      return null;
    }
    return accepted != null ? 'acceptedAnswers only applies to numeric' : null;
  }
}
