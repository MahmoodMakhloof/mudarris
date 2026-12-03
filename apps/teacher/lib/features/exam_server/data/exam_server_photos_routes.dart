part of 'exam_server.dart';

/// Answer photos of essay questions (docs/LAN_EXAM_PROTOCOL.md "Routes"). A photo
/// is kept in `answer_photos` (`uploaded = 0`); its id goes into the answer's
/// `photoIds`, and the `PhotoUploadQueue` uploads it before the snapshot that
/// names it may be sent (Task 13).
extension _PhotoRoutes on ExamServer {
  void _mountPhotoRoutes(Router r) {
    r
      ..post('/api/answer-photo', _handleAnswerPhoto)
      ..post('/api/answer-photo/delete', _handleDeleteAnswerPhoto)
      ..get('/api/answer-photo/<id>', _handleGetAnswerPhoto);
  }

  static const _mimes = {'image/jpeg', 'image/png', 'image/webp'};

  String _photoMime(Object? raw) {
    final m = raw is String ? raw.trim().toLowerCase() : '';
    return _mimes.contains(m) ? m : 'image/jpeg';
  }

  Future<Response> _handleAnswerPhoto(Request request) async {
    final s = _sessionOf(request);
    if (s == null) return _unauthorized();
    final late = _inLateGrace(s);
    final refused = _writeRefusal(s, late: late);
    if (refused != null) return refused;
    if (!late) {
      final stopped = await _notRunning();
      if (stopped != null) return stopped;
    }
    final body = await _readJson(request);
    final qid = (body['questionId'] as String? ?? '').toLowerCase();
    final q = _questionOf(s, qid);
    if (q == null || q.type != QuestionType.essay) {
      return _json({'error': 'invalid_question'}, status: 400);
    }
    Uint8List bytes;
    try {
      bytes = base64Decode((body['data'] as String? ?? '').split(',').last);
    } on Object {
      return _json({'error': 'invalid_photo'}, status: 400);
    }
    if (bytes.isEmpty || bytes.length > ExamServer.maxPhotoBytes) {
      return _json({'error': 'photo_too_large'}, status: 413);
    }
    final list = s.photos.putIfAbsent(qid, () => []);
    // Uploads still being written count too, or several sent at once would all
    // pass the check before any is stored.
    final slot = '${s.studentId}|$qid';
    final inFlight = _photoUploadsInFlight[slot] ?? 0;
    if (list.length + inFlight >= ExamServer.maxPhotosPerQuestion) {
      return _json({'error': 'too_many_photos'}, status: 400);
    }
    _photoUploadsInFlight[slot] = inFlight + 1;
    final id = newId();
    try {
      await _db.insert(LocalTables.answerPhotos, {
        'photo_id': id,
        'exam_id': _content!.exam.id,
        'student_id': s.studentId,
        'bytes': bytes,
        'content_type': _photoMime(body['mime']),
        'uploaded': 0,
      });
    } finally {
      final left = (_photoUploadsInFlight[slot] ?? 1) - 1;
      if (left <= 0) {
        _photoUploadsInFlight.remove(slot);
      } else {
        _photoUploadsInFlight[slot] = left;
      }
    }
    list.add(id);
    s.answeredAt[qid] = _clock();
    s.dirty = true;
    if (s.isFinished) unawaited(_snapshotQuietly(s));
    _changed();
    return _json({'saved': true, 'photoId': id, 'count': list.length});
  }

  Future<Response> _handleDeleteAnswerPhoto(Request request) async {
    final s = _sessionOf(request);
    if (s == null) return _unauthorized();
    if (s.isFinished) return _json({'error': 'cannot_change'}, status: 403);
    final body = await _readJson(request);
    final qid = (body['questionId'] as String? ?? '').toLowerCase();
    final photoId = (body['photoId'] as String? ?? '').toLowerCase();
    final list = s.photos[qid];
    if (list == null || !list.remove(photoId)) {
      return _json({'error': 'not_found'}, status: 404);
    }
    // Only a photo not yet uploaded is dropped; an uploaded one stays in the
    // bucket and is simply not listed in the next snapshot.
    await _db.delete(
      LocalTables.answerPhotos,
      where: 'photo_id = ? AND uploaded = 0',
      whereArgs: [photoId],
    );
    s.answeredAt[qid] = _clock();
    s.dirty = true;
    return _json({'deleted': true});
  }

  /// The student's own photo, for the thumbnail on their page.
  Future<Response> _handleGetAnswerPhoto(Request request, String id) async {
    final s = _sessionOf(request);
    if (s == null) return _unauthorized();
    final photoId = id.toLowerCase();
    if (!s.photos.values.any((l) => l.contains(photoId))) {
      return Response.notFound('');
    }
    final rows = await _db.query(
      LocalTables.answerPhotos,
      columns: ['bytes', 'content_type'],
      where: 'photo_id = ?',
      whereArgs: [photoId],
    );
    if (rows.isEmpty) return Response.notFound('');
    return Response.ok(
      rows.first['bytes']! as List<int>,
      headers: {
        'Content-Type': rows.first['content_type'] as String? ?? 'image/jpeg',
        'Cache-Control': 'private, max-age=3600',
      },
    );
  }
}
