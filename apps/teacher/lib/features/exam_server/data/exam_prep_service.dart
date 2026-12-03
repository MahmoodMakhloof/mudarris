import 'dart:convert';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../../data/db/tables.dart';
import '../../../data/repos/exam_files_repository.dart';
import 'lan_secret_store.dart';

/// What an exam still needs before the LAN server can run it offline.
class PrepStatus {
  const PrepStatus({
    this.missingQuestions = false,
    this.missingEssays = false,
    this.missingImages = 0,
    this.totalImages = 0,
    this.unavailableImages = 0,
    this.missingSecret = false,
    this.staleHash = false,
  });

  /// The questions file is not on this device (also true when [staleHash]).
  final bool missingQuestions;

  /// The exam has essays and their file is not on this device.
  final bool missingEssays;

  /// Referenced images not on this device.
  final int missingImages;

  /// Every image the local files reference (for the card's n/m).
  final int totalImages;

  /// Images the server confirmed it does not have (never uploaded). They cannot
  /// be fetched, so they do not block [ready]; they are reported.
  final int unavailableImages;
  final bool missingSecret;

  /// A file is cached for this exam, but the feed now announces another hash:
  /// the teacher edited the exam. Prepare again (online).
  final bool staleHash;

  bool get ready =>
      !missingQuestions &&
      !missingEssays &&
      missingImages == 0 &&
      !missingSecret &&
      !staleHash;

  @override
  String toString() =>
      'PrepStatus(ready: $ready, missingQuestions: $missingQuestions, '
      'missingEssays: $missingEssays, missingImages: $missingImages, '
      'missingSecret: $missingSecret, staleHash: $staleHash)';
}

class PrepReport {
  const PrepReport({required this.status, this.errors = const []});

  /// The state after every step was tried.
  final PrepStatus status;

  /// One entry per step that failed (network, integrity, secret); the steps
  /// that could still run did run.
  final List<Object> errors;

  bool get ok => status.ready;
}

/// Gets an exam ready to run without the internet: the verified questions (and
/// essays) file, every referenced image, and the tenant's LAN secret. All file
/// work goes through [ExamFilesAccess] (the one verifier and cache, P3-20).
class ExamPrepService {
  ExamPrepService({
    required Database db,
    required ExamFilesAccess files,
    required LanSecretFetcher secrets,
    required LanSecretStore store,
  }) : _db = db,
       _files = files,
       _secrets = secrets,
       _store = store;

  final Database _db;
  final ExamFilesAccess _files;
  final LanSecretFetcher _secrets;
  final LanSecretStore _store;

  String _skippedKey(String examId) => 'exam_prep_unavailable_images:$examId';

  Future<Map<String, dynamic>?> _exam(String examId) async {
    final rows = await _db.query(
      'exams',
      columns: ['data'],
      where: 'id = ?',
      whereArgs: [examId],
    );
    if (rows.isEmpty) return null;
    return jsonDecode(rows.first['data']! as String) as Map<String, dynamic>;
  }

  Future<Set<String>> _skipped(String examId) async {
    final rows = await _db.query(
      LocalTables.localPrefs,
      where: 'key = ?',
      whereArgs: [_skippedKey(examId)],
    );
    if (rows.isEmpty) return {};
    try {
      return {
        for (final x in jsonDecode(rows.first['value']! as String) as List)
          x as String,
      };
    } on Object {
      return {};
    }
  }

  /// Fetches everything. Needs the internet for whatever is not cached yet; a
  /// step that fails is reported in [PrepReport.errors] and the rest still run.
  Future<PrepReport> prepare(String examId) async {
    final errors = <Object>[];
    Future<T?> step<T>(Future<T> Function() f) async {
      try {
        return await f();
      } on Object catch (e) {
        errors.add(e);
        return null;
      }
    }

    await step(() async => _store.save(await _secrets.fetch()));

    final exam = await _exam(examId);
    final essayCount = (exam?['essayCount'] as num?)?.toInt() ?? 0;
    final sets = <ExamFileSet, ExamQuestionFile>{};
    final q = await step(() => _files.questions(examId));
    if (q != null) sets[ExamFileSet.questions] = q;
    if (essayCount > 0) {
      final e = await step(() => _files.essays(examId));
      if (e != null) sets[ExamFileSet.essays] = e;
    }

    // Start over: an image the server lacked last time may be uploaded now.
    final skipped = <String>{};
    for (final entry in sets.entries) {
      final have = await _haveImages(examId);
      final want = entry.value.imageIds
          .where((id) => !have.contains(id) && !skipped.contains(id))
          .toList();
      if (want.isEmpty) continue;
      final got = await step(() => _files.images(examId, entry.key, want));
      if (got != null) {
        final gone = want.where((id) => !got.containsKey(id));
        skipped.addAll(gone);
      }
    }
    if (skipped.isEmpty) {
      await _db.delete(
        LocalTables.localPrefs,
        where: 'key = ?',
        whereArgs: [_skippedKey(examId)],
      );
    } else {
      await _db.insert(LocalTables.localPrefs, {
        'key': _skippedKey(examId),
        'value': jsonEncode(skipped.toList()..sort()),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    return PrepReport(status: await status(examId), errors: errors);
  }

  Future<Set<String>> _haveImages(String examId) async => {
    for (final r in await _db.query(
      LocalTables.examImages,
      columns: ['image_id'],
      where: 'exam_id = ?',
      whereArgs: [examId],
    ))
      r['image_id']! as String,
  };

  /// What is missing on this device. Reads local data only; never the network.
  Future<PrepStatus> status(String examId) async {
    final exam = await _exam(examId);
    final essayCount = (exam?['essayCount'] as num?)?.toInt() ?? 0;

    var stale = false;
    Future<ExamQuestionFile?> local(ExamFileSet set) async {
      try {
        return await _files.readLocal(examId, set);
      } on ExamFileMissing {
        final announced =
            exam?[set == ExamFileSet.essays ? 'essaysHash' : 'questionsHash']
                as String?;
        final cached = await _db.query(
          LocalTables.examFiles,
          columns: ['hash'],
          where: 'exam_id = ? AND set_name = ?',
          whereArgs: [examId, set.wire],
        );
        if (announced != null &&
            cached.isNotEmpty &&
            cached.first['hash'] != announced) {
          stale = true;
        }
        return null;
      }
    }

    final q = await local(ExamFileSet.questions);
    final e = essayCount > 0 ? await local(ExamFileSet.essays) : null;
    final have = await _haveImages(examId);
    final skipped = await _skipped(examId);
    final ids = <String>{...?q?.imageIds, ...?e?.imageIds};
    final missing = ids.where((id) => !have.contains(id));
    final secret = await _store.read();
    return PrepStatus(
      missingQuestions: q == null,
      missingEssays: essayCount > 0 && e == null,
      missingImages: missing.where((id) => !skipped.contains(id)).length,
      totalImages: ids.length,
      unavailableImages: missing.where(skipped.contains).length,
      missingSecret: secret == null,
      staleHash: stale,
    );
  }
}
