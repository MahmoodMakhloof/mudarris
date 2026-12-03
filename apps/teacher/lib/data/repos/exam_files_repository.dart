import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../db/tables.dart';

/// The downloaded file does not hash to what the exam row announces (or is not an
/// exam file at all). It is never cached.
class ExamFileIntegrityError implements Exception {
  const ExamFileIntegrityError(this.message);

  final String message;

  @override
  String toString() => 'ExamFileIntegrityError: $message';
}

/// The signed URL's hash differs from the exam row's: the exam was edited and
/// this device's feed is behind (or the server is). Not damage; retry after the
/// next sync. Still an [ExamFileIntegrityError] for callers that catch that.
class ExamFileStaleHash extends ExamFileIntegrityError {
  const ExamFileStaleHash()
    : super('the server file is not the one the exam row announces');
}

/// The exam has no such file on this device (and none exists yet, or it could not be
/// read without the network). Thrown by [ExamFilesAccess.readLocal].
class ExamFileMissing implements Exception {
  const ExamFileMissing(this.examId, this.set);

  final String examId;
  final ExamFileSet set;

  @override
  String toString() => 'ExamFileMissing(${set.wire} of $examId)';
}

/// `essays-url` refused (403/409): a grader without `run_exams`/`create_exams` may
/// read the essays only once the exam is `finished` (P3-26g).
class EssaysNotAvailableYet implements Exception {
  const EssaysNotAvailableYet();

  @override
  String toString() => 'EssaysNotAvailableYet';
}

/// A signed URL answered something else than 200.
class ExamFileFetchError implements Exception {
  const ExamFileFetchError(this.status);

  final int status;

  @override
  String toString() => 'ExamFileFetchError($status)';
}

/// The Arabic line for a failed exam-file call (never the server's English text).
String examFilesErrorAr(Object e) => switch (e) {
  EssaysNotAvailableYet() =>
    'مقالات الطلاب بتفتح بعد ما الامتحان ينتهي. لو محتاج تصحّح دلوقتي اطلب صلاحية إدارة الامتحان.',
  ExamFileStaleHash() =>
    'الامتحان اتعدّل ولسه التعديل ما وصلش للجهاز. استنى المزامنة وجرّب تاني.',
  ExamFileIntegrityError() =>
    'ملف الامتحان اتغيّر أو اتلف أثناء التحميل. جرّب تاني بإنترنت أحسن.',
  ExamFileMissing() =>
    'ملف الأسئلة مش موجود على الجهاز. افتح الصفحة بالإنترنت مرة واحدة.',
  NetworkException() => 'محتاج اتصال بالإنترنت.',
  ApiException(:final code) => errorMessageAr(code),
  ExamFileFetchError() => 'تعذّر تحميل الملف. جرّب تاني.',
  _ => kGenericErrorAr,
};

/// The server calls the exam files need.
abstract interface class ExamFilesRemote {
  Future<SignedFileUrl> questionsUrl(String examId);
  Future<SignedFileUrl> essaysUrl(String examId);
  Future<ExamImageUrls> imageUrls(
    String examId,
    ExamFileSet set,
    List<String> imageIds,
  );
  Future<AnswerPhotoReadUrls> answerPhotoReadUrls(
    String examId,
    List<AnswerPhotoRef> items,
  );
  Future<ResultsSummary> resultsSummary(String examId);
}

class ApiExamFilesRemote implements ExamFilesRemote {
  const ApiExamFilesRemote(this._api);

  final ExamFilesApi _api;

  @override
  Future<SignedFileUrl> questionsUrl(String examId) =>
      _api.questionsUrl(examId);

  @override
  Future<SignedFileUrl> essaysUrl(String examId) => _api.essaysUrl(examId);

  @override
  Future<ExamImageUrls> imageUrls(
    String examId,
    ExamFileSet set,
    List<String> imageIds,
  ) => _api.imageUrls(examId, set, imageIds);

  @override
  Future<AnswerPhotoReadUrls> answerPhotoReadUrls(
    String examId,
    List<AnswerPhotoRef> items,
  ) => _api.answerPhotoReadUrls(examId, items);

  @override
  Future<ResultsSummary> resultsSummary(String examId) =>
      _api.resultsSummary(examId);
}

/// What the exam screens (and the LAN server) need from the exam files.
abstract interface class ExamFilesAccess {
  /// The questions file (every question with its answer key): needs
  /// `run_exams` or `create_exams` on the server.
  Future<ExamQuestionFile> questions(String examId);

  /// The essays file (no answer keys).
  Future<ExamQuestionFile> essays(String examId);

  /// The cached, verified file; never touches the network. Throws
  /// [ExamFileMissing].
  Future<ExamQuestionFile> readLocal(String examId, ExamFileSet set);

  /// Image bytes by image id, fetched in chunks of 300 per call. Ids the set's
  /// file does not reference, or whose image was never uploaded, are left out.
  Future<Map<String, Uint8List>> images(
    String examId,
    ExamFileSet set,
    Iterable<String> imageIds,
  );

  /// Short-lived read URLs of answer photos, by photo id (200 per call).
  Future<Map<String, String>> answerPhotoUrls(
    String examId,
    List<AnswerPhotoRef> photos,
  );
}

/// The ONE verifier and cache of exam files (P3-20). A file is served from
/// `exam_files` when its hash equals the exam row's `questionsHash` /
/// `essaysHash`; otherwise it is fetched from its signed URL, checked
/// (`sha256(canonicalJson(file without hash)) == hash`) and stored. A body that
/// fails the check throws [ExamFileIntegrityError] and is never stored.
class ExamFilesRepository implements ExamFilesAccess {
  ExamFilesRepository({
    required Database db,
    required ExamFilesRemote remote,
    required http.Client client,
    DateTime Function()? now,
    Duration? fetchTimeout,
  }) : _db = db,
       _remote = remote,
       _http = client,
       _now = now ?? DateTime.now,
       _timeout = fetchTimeout ?? const Duration(seconds: 30);

  final Database _db;
  final ExamFilesRemote _remote;
  final http.Client _http;
  final DateTime Function() _now;
  final Duration _timeout;

  static const _imageChunk = 300;
  static const _photoChunk = 200;

  /// The hash the exam row announces for [set]; null when it has none.
  Future<String?> _announced(String examId, ExamFileSet set) async {
    final rows = await _db.query(
      'exams',
      columns: ['data'],
      where: 'id = ?',
      whereArgs: [examId],
    );
    if (rows.isEmpty) return null;
    final data = jsonDecode(rows.first['data']! as String) as Map;
    return data[set == ExamFileSet.essays ? 'essaysHash' : 'questionsHash']
        as String?;
  }

  Future<ExamQuestionFile?> _cached(
    String hash,
    String examId,
    ExamFileSet set,
  ) async {
    final rows = await _db.query(
      LocalTables.examFiles,
      where: 'hash = ? AND exam_id = ? AND set_name = ?',
      whereArgs: [hash, examId, set.wire],
    );
    if (rows.isEmpty) return null;
    try {
      final f = ExamQuestionFile.parse(
        rows.first['body']! as String,
        expectedHash: hash,
      );
      if (f.examId == examId && f.set == set) return f;
    } on Object {
      // A damaged cache row is dropped below.
    }
    await _db.delete(
      LocalTables.examFiles,
      where: 'hash = ?',
      whereArgs: [hash],
    );
    return null;
  }

  @override
  Future<ExamQuestionFile> readLocal(String examId, ExamFileSet set) async {
    final hash = await _announced(examId, set);
    if (hash == null) throw ExamFileMissing(examId, set);
    final f = await _cached(hash, examId, set);
    if (f == null) throw ExamFileMissing(examId, set);
    return f;
  }

  @override
  Future<ExamQuestionFile> questions(String examId) =>
      _load(examId, ExamFileSet.questions);

  @override
  Future<ExamQuestionFile> essays(String examId) =>
      _load(examId, ExamFileSet.essays);

  Future<ExamQuestionFile> _load(String examId, ExamFileSet set) async {
    final hash = await _announced(examId, set);
    if (hash == null) throw ExamFileMissing(examId, set);
    final cached = await _cached(hash, examId, set);
    if (cached != null) return cached;

    final SignedFileUrl signed;
    try {
      signed = set == ExamFileSet.questions
          ? await _remote.questionsUrl(examId)
          : await _remote.essaysUrl(examId);
    } on ApiException catch (e) {
      if (set == ExamFileSet.essays && (e.status == 403 || e.status == 409)) {
        throw const EssaysNotAvailableYet();
      }
      rethrow;
    }
    if (signed.hash != hash) {
      throw const ExamFileStaleHash();
    }
    final body = await _fetch(signed.url);
    final ExamQuestionFile file;
    try {
      file = ExamQuestionFile.parse(body, expectedHash: hash);
    } on ExamFileHashMismatch {
      throw const ExamFileIntegrityError('hash mismatch');
    } on Object {
      throw const ExamFileIntegrityError('not an exam file');
    }
    if (file.examId != examId || file.set != set) {
      throw const ExamFileIntegrityError('file of another exam or set');
    }
    await _db.transaction((tx) async {
      // One file per (exam, set): an older hash is stale now.
      await tx.delete(
        LocalTables.examFiles,
        where: 'exam_id = ? AND set_name = ?',
        whereArgs: [examId, set.wire],
      );
      await tx.insert(LocalTables.examFiles, {
        'hash': hash,
        'exam_id': examId,
        'set_name': set.wire,
        'body': body,
        'fetched_at': _now().millisecondsSinceEpoch,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
    return file;
  }

  /// GET with a timeout; a hung or dropped connection is a [NetworkException]
  /// (the Arabic "needs internet" line), never a raw `TimeoutException`.
  Future<http.Response> _get(String url) async {
    try {
      return await _http.get(Uri.parse(url)).timeout(_timeout);
    } on TimeoutException {
      throw NetworkException('timeout', isTimeout: true);
    } on http.ClientException catch (e) {
      throw NetworkException(e.message);
    } on SocketException catch (e) {
      throw NetworkException(e.message);
    } on FormatException {
      throw const ExamFileIntegrityError('bad file url');
    }
  }

  Future<String> _fetch(String url) async {
    final r = await _get(url);
    if (r.statusCode != 200) throw ExamFileFetchError(r.statusCode);
    try {
      return utf8.decode(r.bodyBytes);
    } on FormatException {
      throw const ExamFileIntegrityError('not UTF-8');
    }
  }

  @override
  Future<Map<String, Uint8List>> images(
    String examId,
    ExamFileSet set,
    Iterable<String> imageIds,
  ) async {
    final wanted = imageIds.toSet().toList();
    final out = <String, Uint8List>{};
    if (wanted.isEmpty) return out;
    final stored = await _db.query(
      LocalTables.examImages,
      where: 'exam_id = ?',
      whereArgs: [examId],
    );
    for (final r in stored) {
      final id = r['image_id']! as String;
      if (wanted.contains(id)) out[id] = r['bytes']! as Uint8List;
    }
    final missing = [
      for (final id in wanted)
        if (!out.containsKey(id)) id,
    ];
    for (var i = 0; i < missing.length; i += _imageChunk) {
      final chunk = missing.sublist(
        i,
        i + _imageChunk > missing.length ? missing.length : i + _imageChunk,
      );
      final urls = await _remote.imageUrls(examId, set, chunk);
      for (final u in urls.items) {
        final r = await _get(u.url);
        if (r.statusCode == 404) continue;
        if (r.statusCode != 200) throw ExamFileFetchError(r.statusCode);
        final bytes = Uint8List.fromList(r.bodyBytes);
        await _db.insert(LocalTables.examImages, {
          'exam_id': examId,
          'image_id': u.imageId,
          'bytes': bytes,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
        out[u.imageId] = bytes;
      }
    }
    return out;
  }

  @override
  Future<Map<String, String>> answerPhotoUrls(
    String examId,
    List<AnswerPhotoRef> photos,
  ) async {
    final out = <String, String>{};
    for (var i = 0; i < photos.length; i += _photoChunk) {
      final chunk = photos.sublist(
        i,
        i + _photoChunk > photos.length ? photos.length : i + _photoChunk,
      );
      final r = await _remote.answerPhotoReadUrls(examId, chunk);
      for (final u in r.items) {
        out[u.photoId] = u.url;
      }
    }
    return out;
  }
}
