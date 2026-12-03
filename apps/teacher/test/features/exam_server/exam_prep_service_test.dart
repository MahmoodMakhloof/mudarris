import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/data/repos/exam_files_repository.dart';
import 'package:mudarris_teacher/features/exam_server/data/exam_prep_service.dart';
import 'package:mudarris_teacher/features/exam_server/data/lan_secret_store.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../support/ffi_db_opener.dart';
import '../../support/memory_kv.dart';

const _tenant = '00000000-0000-4000-8000-0000000000aa';
const _exam = '00000000-0000-4000-8000-0000000000f1';
const _q1 = '00000000-0000-4000-8000-0000000000c1';
const _q2 = '00000000-0000-4000-8000-0000000000c2';
const _e1 = '00000000-0000-4000-8000-0000000000c3';
const _img = '00000000-0000-4000-8000-0000000000d1';
const _img2 = '00000000-0000-4000-8000-0000000000d2';
const _secret = 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8';

Map<String, dynamic> _question(
  String id,
  int pos, {
  String type = 'mcq',
  String? imageId,
}) => {
  'id': id,
  'position': pos,
  'type': type,
  'isBonus': false,
  'marks': '2.00',
  'difficulty': 'easy',
  'text': 'سؤال $pos',
  'imageId': imageId,
  'optionCount': type == 'mcq' ? 4 : null,
  'options': type == 'mcq' ? ['1', '2', '3', '4'] : null,
  'optionsInImage': false,
  'explanation': null,
  'explanationImageId': null,
  'cancelled': false,
  if (type == 'mcq') 'correctOptions': [1],
  if (type == 'mcq') 'acceptedAnswers': null,
};

({String body, String hash}) _file(
  String set,
  List<Map<String, dynamic>> questions,
) {
  final core = {'examId': _exam, 'set': set, 'questions': questions};
  final hash = ExamQuestionFile.hashOf(core);
  return (body: canonicalJson({...core, 'hash': hash}), hash: hash);
}

class _Remote implements ExamFilesRemote {
  _Remote(this.files);

  /// 'questions' / 'essays' -> file.
  final Map<String, ({String body, String hash})> files;
  bool offline = false;
  final knownImages = <String>{_img, _img2};
  final imageCalls = <List<String>>[];

  void _net() {
    if (offline) throw NetworkException('offline');
  }

  SignedFileUrl _signed(String set) => SignedFileUrl.fromJson({
    'url': 'https://files.test/$set.json',
    'expiresAt': 'x',
    'hash': files[set]!.hash,
    'bytes': 1,
  });

  @override
  Future<SignedFileUrl> questionsUrl(String examId) async {
    _net();
    return _signed('questions');
  }

  @override
  Future<SignedFileUrl> essaysUrl(String examId) async {
    _net();
    return _signed('essays');
  }

  @override
  Future<ExamImageUrls> imageUrls(
    String examId,
    ExamFileSet set,
    List<String> imageIds,
  ) async {
    _net();
    imageCalls.add(imageIds);
    return ExamImageUrls.fromJson({
      'items': [
        for (final id in imageIds)
          if (knownImages.contains(id))
            {
              'imageId': id,
              'url': 'https://files.test/img/$id',
              'expiresAt': 'x',
            },
      ],
      'unknown': [
        for (final id in imageIds)
          if (!knownImages.contains(id)) id,
      ],
    });
  }

  @override
  Future<AnswerPhotoReadUrls> answerPhotoReadUrls(
    String examId,
    List<AnswerPhotoRef> items,
  ) => throw UnimplementedError();

  @override
  Future<ResultsSummary> resultsSummary(String examId) =>
      throw UnimplementedError();
}

class _Secrets implements LanSecretFetcher {
  bool offline = false;
  int calls = 0;
  bool blind = false;

  @override
  Future<LanSecretInfo> fetch() async {
    calls++;
    if (offline) throw NetworkException('offline');
    return LanSecretInfo.fromJson({
      'current': {'version': 1, if (!blind) 'secret': _secret},
      'previous': null,
    });
  }
}

Future<void> _putExam(
  Database db, {
  String? questionsHash,
  String? essaysHash,
  int essayCount = 0,
}) => db.insert('exams', {
  'id': _exam,
  'data': jsonEncode({
    'id': _exam,
    'questionsHash': questionsHash,
    'essaysHash': essaysHash,
    'essayCount': essayCount,
  }),
  'pending': 0,
});

void main() {
  late Database db;
  late _Remote remote;
  late _Secrets secrets;
  late MemoryKv kv;
  late bool httpOffline;

  ExamPrepService service() => ExamPrepService(
    db: db,
    files: ExamFilesRepository(
      db: db,
      remote: remote,
      client: MockClient((req) async {
        if (httpOffline) throw http.ClientException('offline');
        if (req.url.path.startsWith('/img/')) {
          return http.Response.bytes([1, 2, 3], 200);
        }
        final set = req.url.path.contains('essays') ? 'essays' : 'questions';
        return http.Response.bytes(utf8.encode(remote.files[set]!.body), 200);
      }),
    ),
    secrets: secrets,
    store: LanSecretStore(kv, _tenant),
  );

  setUp(() async {
    db = await FfiDbOpener().open('prep');
    kv = MemoryKv();
    secrets = _Secrets();
    httpOffline = false;
  });
  tearDown(() => db.close());

  test('prepare while offline fails with missingSecret', () async {
    final q = _file('questions', [_question(_q1, 1)]);
    remote = _Remote({'questions': q})..offline = true;
    secrets.offline = true;
    await _putExam(db, questionsHash: q.hash);
    final report = await service().prepare(_exam);
    expect(report.status.ready, isFalse);
    expect(report.status.missingSecret, isTrue);
    expect(report.status.missingQuestions, isTrue);
    expect(report.errors, isNotEmpty);
  });

  test('after prepare, status is ready with the network off', () async {
    final q = _file('questions', [
      _question(_q1, 1, imageId: _img),
      _question(_q2, 2),
    ]);
    final e = _file('essays', [
      _question(_e1, 3, type: 'essay', imageId: _img2),
    ]);
    remote = _Remote({'questions': q, 'essays': e});
    await _putExam(
      db,
      questionsHash: q.hash,
      essaysHash: e.hash,
      essayCount: 1,
    );
    final svc = service();
    final report = await svc.prepare(_exam);
    expect(report.status.ready, isTrue, reason: '${report.errors}');
    expect(report.errors, isEmpty);
    expect(await db.query(LocalTables.examImages), hasLength(2));

    // Network off: nothing is requested any more.
    remote.offline = true;
    secrets.offline = true;
    httpOffline = true;
    final callsBefore = secrets.calls;
    final status = await svc.status(_exam);
    expect(status.ready, isTrue);
    expect(status.missingImages, 0);
    expect(secrets.calls, callsBefore);
    // The secret is in secure storage under the tenant key.
    expect(kv.values.keys, ['lan_secret_$_tenant']);
  });

  test('a changed questionsHash in the feed is staleHash', () async {
    final q = _file('questions', [_question(_q1, 1)]);
    remote = _Remote({'questions': q});
    await _putExam(db, questionsHash: q.hash);
    final svc = service();
    await svc.prepare(_exam);
    expect((await svc.status(_exam)).ready, isTrue);
    final changed = _file('questions', [_question(_q1, 1), _question(_q2, 2)]);
    await db.update('exams', {
      'data': jsonEncode({
        'id': _exam,
        'questionsHash': changed.hash,
        'essayCount': 0,
      }),
    });
    final status = await svc.status(_exam);
    expect(status.staleHash, isTrue);
    expect(status.ready, isFalse);
  });

  test(
    'a never-prepared exam is missing questions, images and secret',
    () async {
      final q = _file('questions', [_question(_q1, 1, imageId: _img)]);
      remote = _Remote({'questions': q});
      await _putExam(db, questionsHash: q.hash);
      final status = await service().status(_exam);
      expect(status.ready, isFalse);
      expect(status.missingQuestions, isTrue);
      expect(status.missingSecret, isTrue);
      expect(status.staleHash, isFalse);
    },
  );

  test('missing images are counted once the file is local', () async {
    final q = _file('questions', [
      _question(_q1, 1, imageId: _img),
      _question(_q2, 2, imageId: _img2),
    ]);
    remote = _Remote({'questions': q});
    await _putExam(db, questionsHash: q.hash);
    final svc = service();
    await svc.prepare(_exam);
    await db.delete(
      LocalTables.examImages,
      where: 'image_id = ?',
      whereArgs: [_img2],
    );
    final status = await svc.status(_exam);
    expect(status.missingImages, 1);
    expect(status.ready, isFalse);
    // The prep card shows n/m: m is every referenced image.
    expect(status.totalImages, 2);
  });

  test('image ids go in chunks of at most 300 per call', () async {
    final ids = [
      for (var i = 0; i < 650; i++)
        '00000000-0000-4000-8000-${i.toRadixString(16).padLeft(12, '0')}',
    ];
    final qs = [
      for (var i = 0; i < ids.length; i++)
        _question(
          '10000000-0000-4000-8000-${i.toRadixString(16).padLeft(12, '0')}',
          i + 1,
          imageId: ids[i],
        ),
    ];
    final q = _file('questions', qs);
    remote = _Remote({'questions': q})..knownImages.addAll(ids);
    await _putExam(db, questionsHash: q.hash);
    final report = await service().prepare(_exam);
    expect(report.status.ready, isTrue, reason: '${report.errors}');
    expect(remote.imageCalls.map((c) => c.length), [300, 300, 50]);
  });

  test(
    'an image the server never had does not block ready but is reported',
    () async {
      final q = _file('questions', [_question(_q1, 1, imageId: _img)]);
      remote = _Remote({'questions': q})..knownImages.clear();
      await _putExam(db, questionsHash: q.hash);
      final svc = service();
      final report = await svc.prepare(_exam);
      expect(report.status.ready, isTrue);
      expect(report.status.unavailableImages, 1);
      expect((await svc.status(_exam)).unavailableImages, 1);
    },
  );

  test(
    'a rotation blind answer (no secret) is an error, not a stored secret',
    () async {
      final q = _file('questions', [_question(_q1, 1)]);
      remote = _Remote({'questions': q});
      secrets.blind = true;
      await _putExam(db, questionsHash: q.hash);
      final report = await service().prepare(_exam);
      expect(report.status.missingSecret, isTrue);
      expect(kv.values, isEmpty);
    },
  );
}
