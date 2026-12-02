import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../db/tables.dart';

/// Uploads exam answer photos kept in `answer_photos` before the command that names
/// them (`photoIds`) may be sent.
class PhotoUploadQueue {
  PhotoUploadQueue({
    required Database db,
    required ExamFilesApi api,
    required http.Client putClient,
  }) : _db = db,
       _api = api,
       _http = putClient;

  final Database _db;
  final ExamFilesApi _api;
  final http.Client _http;

  /// True unless a local `answer_photos` row for [photoId] is still `uploaded = 0`.
  /// A photo with no local row has nothing to upload.
  Future<bool> isUploaded(String photoId) async {
    final rows = await _db.query(
      LocalTables.answerPhotos,
      columns: ['uploaded'],
      where: 'photo_id = ?',
      whereArgs: [photoId],
    );
    return rows.isEmpty || (rows.first['uploaded'] as int? ?? 0) != 0;
  }

  /// Uploads every `uploaded = 0` photo: up to 50 per upload-URL request, each PUT
  /// with exactly the returned headers. A failed request or PUT leaves the row for
  /// the next drain. Returns how many were uploaded.
  Future<int> drain() async {
    // No blobs here: each photo's bytes are loaded one row at a time, at PUT time.
    final rows = await _db.rawQuery(
      'SELECT photo_id, exam_id, student_id, content_type, '
      'length(bytes) AS size FROM ${LocalTables.answerPhotos} '
      'WHERE uploaded = 0 ORDER BY exam_id, rowid',
    );
    final byExam = <String, List<Map<String, Object?>>>{};
    for (final r in rows) {
      byExam.putIfAbsent(r['exam_id']! as String, () => []).add(r);
    }
    var done = 0;
    for (final entry in byExam.entries) {
      for (var i = 0; i < entry.value.length; i += 50) {
        final chunk = entry.value.sublist(
          i,
          i + 50 > entry.value.length ? entry.value.length : i + 50,
        );
        final byId = {for (final r in chunk) r['photo_id']! as String: r};
        List<AnswerPhotoUploadUrl> urls;
        try {
          urls = await _api.answerPhotoUploadUrls(entry.key, [
            for (final r in chunk)
              AnswerPhotoUpload(
                studentId: r['student_id']! as String,
                photoId: r['photo_id']! as String,
                contentType: r['content_type']! as String,
                bytes: r['size']! as int,
              ),
          ]);
        } on ApiException {
          continue;
        } on NetworkException {
          continue;
        } on http.ClientException {
          continue;
        }
        for (final u in urls) {
          if (!byId.containsKey(u.photoId)) continue;
          try {
            final blob = await _db.query(
              LocalTables.answerPhotos,
              columns: ['bytes'],
              where: 'photo_id = ?',
              whereArgs: [u.photoId],
            );
            if (blob.isEmpty) continue;
            final req = http.Request('PUT', Uri.parse(u.url))
              ..headers.addAll(u.headers)
              ..bodyBytes = blob.first['bytes']! as Uint8List;
            final res = await http.Response.fromStream(
              await _http.send(req),
            );
            if (res.statusCode < 200 || res.statusCode > 299) continue;
          } on http.ClientException {
            continue;
          }
          await _db.update(
            LocalTables.answerPhotos,
            {'uploaded': 1},
            where: 'photo_id = ?',
            whereArgs: [u.photoId],
          );
          done++;
        }
      }
    }
    return done;
  }
}
