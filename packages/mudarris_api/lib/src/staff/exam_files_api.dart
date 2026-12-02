import '../core/marks.dart';
import '../exams/question_file.dart';
import '../feed/feed_enums.dart';
import '../http/api_client.dart';

Map<String, dynamic> _m(Object? v) => (v as Map).cast<String, dynamic>();
List<Map<String, dynamic>> _items(Object? v) => [
  for (final x in v as List) _m(x),
];

/// A signed GET for a question/essays file (valid 300 s: fetch right away).
class SignedFileUrl {
  SignedFileUrl.fromJson(Map<String, dynamic> json)
    : url = json['url'] as String,
      expiresAt = json['expiresAt'] as String,
      hash = json['hash'] as String,
      bytes = json['bytes'] as int;

  final String url;
  final String expiresAt;

  /// sha256 hex of the file; equals the exam row's `questionsHash` / `essaysHash`.
  final String hash;
  final int bytes;
}

/// A signed GET for one image.
class SignedImageUrl {
  SignedImageUrl.fromJson(Map<String, dynamic> json)
    : imageId = json['imageId'] as String,
      url = json['url'] as String,
      expiresAt = json['expiresAt'] as String;

  final String imageId;
  final String url;
  final String expiresAt;
}

/// `POST /exams/:id/image-urls` answer: ids not referenced by that set's file are in [unknown].
class ExamImageUrls {
  ExamImageUrls.fromJson(Map<String, dynamic> json)
    : items = _items(json['items']).map(SignedImageUrl.fromJson).toList(),
      unknown = [
        for (final x in json['unknown'] as List? ?? const []) x as String,
      ];

  final List<SignedImageUrl> items;
  final List<String> unknown;
}

/// An answer photo to upload: `contentType` is `image/jpeg|png|webp`, `bytes` 1..5242880.
class AnswerPhotoUpload {
  const AnswerPhotoUpload({
    required this.studentId,
    required this.photoId,
    required this.contentType,
    required this.bytes,
  });

  final String studentId;
  final String photoId;
  final String contentType;
  final int bytes;

  Map<String, Object?> toJson() => {
    'studentId': studentId,
    'photoId': photoId,
    'contentType': contentType,
    'bytes': bytes,
  };
}

/// A signed PUT for an answer photo (600 s). Send exactly [headers] and a body of exactly the declared bytes.
class AnswerPhotoUploadUrl {
  AnswerPhotoUploadUrl.fromJson(Map<String, dynamic> json)
    : studentId = json['studentId'] as String,
      photoId = json['photoId'] as String,
      url = json['url'] as String,
      expiresAt = json['expiresAt'] as String,
      headers = _m(json['headers']).map((k, v) => MapEntry(k, v as String));

  final String studentId;
  final String photoId;
  final String url;
  final String expiresAt;
  final Map<String, String> headers;
}

/// (student, photo) pair.
class AnswerPhotoRef {
  const AnswerPhotoRef({required this.studentId, required this.photoId});

  factory AnswerPhotoRef.fromJson(Map<String, dynamic> json) => AnswerPhotoRef(
    studentId: json['studentId'] as String,
    photoId: json['photoId'] as String,
  );

  final String studentId;
  final String photoId;

  Map<String, Object?> toJson() => {'studentId': studentId, 'photoId': photoId};
}

class AnswerPhotoReadUrl {
  AnswerPhotoReadUrl.fromJson(Map<String, dynamic> json)
    : studentId = json['studentId'] as String,
      photoId = json['photoId'] as String,
      url = json['url'] as String,
      expiresAt = json['expiresAt'] as String;

  final String studentId;
  final String photoId;
  final String url;
  final String expiresAt;
}

/// Read URLs exist only for photo ids in that student's result; the rest are [unknown].
class AnswerPhotoReadUrls {
  AnswerPhotoReadUrls.fromJson(Map<String, dynamic> json)
    : items = _items(json['items']).map(AnswerPhotoReadUrl.fromJson).toList(),
      unknown = _items(
        json['unknown'] ?? const <Object>[],
      ).map(AnswerPhotoRef.fromJson).toList();

  final List<AnswerPhotoReadUrl> items;
  final List<AnswerPhotoRef> unknown;
}

/// A question-bank image to upload (`bytes` 1..2097152).
class BankImageUpload {
  const BankImageUpload({
    required this.imageId,
    required this.contentType,
    required this.bytes,
  });

  final String imageId;
  final String contentType;
  final int bytes;

  Map<String, Object?> toJson() => {
    'imageId': imageId,
    'contentType': contentType,
    'bytes': bytes,
  };
}

/// A signed PUT for a bank image (600 s). Send exactly [headers].
class BankImageUploadUrl {
  BankImageUploadUrl.fromJson(Map<String, dynamic> json)
    : imageId = json['imageId'] as String,
      url = json['url'] as String,
      expiresAt = json['expiresAt'] as String,
      headers = _m(json['headers']).map((k, v) => MapEntry(k, v as String));

  final String imageId;
  final String url;
  final String expiresAt;
  final Map<String, String> headers;
}

/// One LAN secret version. [secret] (base64url, 32 bytes) is null in a rotate answer for a
/// caller without `run_exams`. Never log it.
class LanSecretVersion {
  LanSecretVersion.fromJson(Map<String, dynamic> json)
    : version = json['version'] as int,
      secret = json['secret'] as String?,
      validUntil = json['validUntil'] as String?;

  final int version;
  final String? secret;

  /// Only on `previous`: the end of its 24 h grace window.
  final String? validUntil;

  @override
  String toString() =>
      'LanSecretVersion(v$version${secret == null ? '' : ', secret: ***'})';
}

/// `GET /exams/lan-secret` and `POST /exams/lan-secret/rotate`.
class LanSecretInfo {
  LanSecretInfo.fromJson(Map<String, dynamic> json)
    : current = LanSecretVersion.fromJson(_m(json['current'])),
      previous = json['previous'] == null
          ? null
          : LanSecretVersion.fromJson(_m(json['previous']));

  final LanSecretVersion current;

  /// The latest rotated-out version while inside its grace window, else null.
  final LanSecretVersion? previous;

  /// False for a blind rotation (no `secret` keys): re-read with `lanSecret()`.
  bool get hasSecrets => current.secret != null;

  @override
  String toString() => 'LanSecretInfo(current: $current, previous: $previous)';
}

/// One `ranking` row of the results summary.
class RankingEntry {
  RankingEntry.fromJson(Map<String, dynamic> json)
    : studentId = json['studentId'] as String,
      rank = json['rank'] as int?,
      effectiveScore = Marks.parse(json['effectiveScore'] as String),
      totalMarks = Marks.parse(json['totalMarks'] as String),
      percentage = Marks.parse(json['percentage'] as String),
      status = ResultStatus.decode(json['status']),
      essayState = EssayState.decode(json['essayState']),
      offRoster = json['offRoster'] as bool;

  final String studentId;
  final int? rank;
  final Marks effectiveScore;
  final Marks totalMarks;
  final Marks percentage;
  final ResultStatus? status;
  final EssayState essayState;
  final bool offRoster;
}

/// `GET /exams/:id/results/summary` (`view_results`).
class ResultsSummary {
  ResultsSummary.fromJson(Map<String, dynamic> json)
    : examId = json['examId'] as String,
      participants = json['participants'] as int,
      absent = json['absent'] as int,
      inProgress = json['inProgress'] as int,
      submitted = json['submitted'] as int,
      timedOut = json['timedOut'] as int,
      blocked = json['blocked'] as int,
      pendingEssays = json['pendingEssays'] as int,
      average = _marksOrNull(json['average']),
      highest = _marksOrNull(json['highest']),
      lowest = _marksOrNull(json['lowest']),
      ranking = _items(json['ranking']).map(RankingEntry.fromJson).toList();

  static Marks? _marksOrNull(Object? v) =>
      v == null ? null : Marks.parse(v as String);

  final String examId;
  final int participants;
  final int absent;
  final int inProgress;
  final int submitted;
  final int timedOut;
  final int blocked;
  final int pendingEssays;

  /// Percentages over rankable results; null when there are none.
  final Marks? average;
  final Marks? highest;
  final Marks? lowest;
  final List<RankingEntry> ranking;
}

/// Exam files, images, answer photos, bank images, the LAN secret and the results summary
/// (docs/SYNC_PROTOCOL.md "Exams"). Every URL is short-lived: use it at once.
class ExamFilesApi {
  ExamFilesApi(this._api);

  final ApiClient _api;

  static void _range(int n, int max, String name) {
    if (n < 1 || n > max) {
      throw ArgumentError.value(n, name, 'must be 1..$max items');
    }
  }

  /// `run_exams` or `create_exams`. `404 not_found` for an exam with no questions.
  Future<SignedFileUrl> questionsUrl(String examId) async =>
      SignedFileUrl.fromJson(
        (await _api.send('GET', '/exams/$examId/questions-url')).jsonMap,
      );

  /// `grade_exams` (alone: only once the exam is `finished`), `run_exams` or `create_exams`.
  Future<SignedFileUrl> essaysUrl(String examId) async =>
      SignedFileUrl.fromJson(
        (await _api.send('GET', '/exams/$examId/essays-url')).jsonMap,
      );

  /// 1..300 image ids per call (callers chunk).
  Future<ExamImageUrls> imageUrls(
    String examId,
    ExamFileSet set,
    List<String> imageIds,
  ) async {
    _range(imageIds.length, 300, 'imageIds');
    if (set == ExamFileSet.unknown) throw ArgumentError.value(set, 'set');
    final r = await _api.send(
      'POST',
      '/exams/$examId/image-urls',
      query: {'set': set.wire},
      json: {'imageIds': imageIds},
    );
    return ExamImageUrls.fromJson(r.jsonMap);
  }

  /// 1..50 photos per call.
  Future<List<AnswerPhotoUploadUrl>> answerPhotoUploadUrls(
    String examId,
    List<AnswerPhotoUpload> photos,
  ) async {
    _range(photos.length, 50, 'photos');
    final r = await _api.send(
      'POST',
      '/exams/$examId/answer-photos/upload-urls',
      json: {
        'photos': [for (final p in photos) p.toJson()],
      },
    );
    return _items(
      r.jsonMap['items'],
    ).map(AnswerPhotoUploadUrl.fromJson).toList();
  }

  /// 1..200 pairs per call.
  Future<AnswerPhotoReadUrls> answerPhotoReadUrls(
    String examId,
    List<AnswerPhotoRef> items,
  ) async {
    _range(items.length, 200, 'items');
    final r = await _api.send(
      'POST',
      '/exams/$examId/answer-photos/read-urls',
      json: {
        'items': [for (final i in items) i.toJson()],
      },
    );
    return AnswerPhotoReadUrls.fromJson(r.jsonMap);
  }

  /// `create_exams`; 1..50 images per call.
  Future<List<BankImageUploadUrl>> bankImageUploadUrls(
    List<BankImageUpload> items,
  ) async {
    _range(items.length, 50, 'items');
    final r = await _api.send(
      'POST',
      '/question-bank/image-upload-urls',
      json: {
        'items': [for (final i in items) i.toJson()],
      },
    );
    return _items(r.jsonMap['items']).map(BankImageUploadUrl.fromJson).toList();
  }

  /// `create_exams`; 1..300 ids per call. A URL may 404 if the image was never uploaded.
  Future<List<SignedImageUrl>> bankImageReadUrls(List<String> imageIds) async {
    _range(imageIds.length, 300, 'imageIds');
    final r = await _api.send(
      'POST',
      '/question-bank/image-read-urls',
      json: {'imageIds': imageIds},
    );
    return _items(r.jsonMap['items']).map(SignedImageUrl.fromJson).toList();
  }

  /// `run_exams`. Keep the secret only in secure storage.
  Future<LanSecretInfo> lanSecret() async => LanSecretInfo.fromJson(
    (await _api.send('GET', '/exams/lan-secret')).jsonMap,
  );

  /// `manage_settings`. Without `run_exams` (and not owner) the answer has no `secret` keys.
  Future<LanSecretInfo> rotateLanSecret() async => LanSecretInfo.fromJson(
    (await _api.send('POST', '/exams/lan-secret/rotate')).jsonMap,
  );

  Future<ResultsSummary> resultsSummary(String examId) async =>
      ResultsSummary.fromJson(
        (await _api.send('GET', '/exams/$examId/results/summary')).jsonMap,
      );
}
