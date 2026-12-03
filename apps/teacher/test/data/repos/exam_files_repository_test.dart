import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/data/repos/exam_files_repository.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../support/ffi_db_opener.dart';

const _exam = '00000000-0000-4000-8000-0000000000f1';
const _q1 = '00000000-0000-4000-8000-0000000000c1';
const _q2 = '00000000-0000-4000-8000-0000000000c2';
const _img = '00000000-0000-4000-8000-0000000000d1';

Map<String, dynamic> _question(String id, int pos, {String type = 'mcq'}) => {
  'id': id,
  'position': pos,
  'type': type,
  'isBonus': false,
  'marks': '2.00',
  'difficulty': 'easy',
  'text': 'سؤال $pos',
  'imageId': pos == 1 ? _img : null,
  'optionCount': type == 'mcq' ? 4 : null,
  'options': type == 'mcq' ? ['1', '2', '3', '4'] : null,
  'optionsInImage': false,
  'explanation': null,
  'explanationImageId': null,
  'cancelled': false,
  if (type == 'mcq') 'correctOptions': [1],
  if (type == 'mcq') 'acceptedAnswers': null,
};

/// The body the server would serve: canonical JSON with the file's own hash.
({String body, String hash}) fileBody(
  String set,
  List<Map<String, dynamic>> questions, {
  String examId = _exam,
}) {
  final core = {'examId': examId, 'set': set, 'questions': questions};
  final hash = ExamQuestionFile.hashOf(core);
  return (body: canonicalJson({...core, 'hash': hash}), hash: hash);
}

class FakeRemote implements ExamFilesRemote {
  final urlCalls = <String>[];
  final imageCalls = <List<String>>[];
  final photoCalls = <List<AnswerPhotoRef>>[];
  String? hashOverride;
  String? fileHash;
  Object? essaysError;
  final knownImages = <String>{};

  @override
  Future<SignedFileUrl> questionsUrl(String examId) async {
    urlCalls.add('questions');
    return SignedFileUrl.fromJson({
      'url': 'https://files.test/questions.json',
      'expiresAt': '2026-12-01T10:05:00.000Z',
      'hash': hashOverride ?? fileHash!,
      'bytes': 1,
    });
  }

  @override
  Future<SignedFileUrl> essaysUrl(String examId) async {
    urlCalls.add('essays');
    if (essaysError != null) throw essaysError!;
    return SignedFileUrl.fromJson({
      'url': 'https://files.test/essays.json',
      'expiresAt': '2026-12-01T10:05:00.000Z',
      'hash': hashOverride ?? fileHash!,
      'bytes': 1,
    });
  }

  @override
  Future<ExamImageUrls> imageUrls(
    String examId,
    ExamFileSet set,
    List<String> imageIds,
  ) async {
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
  ) async {
    photoCalls.add(items);
    return AnswerPhotoReadUrls.fromJson({
      'items': [
        for (final i in items)
          {
            'studentId': i.studentId,
            'photoId': i.photoId,
            'url': 'https://files.test/p/${i.photoId}',
            'expiresAt': 'x',
          },
      ],
      'unknown': <Object>[],
    });
  }

  @override
  Future<ResultsSummary> resultsSummary(String examId) =>
      throw UnimplementedError();
}

Future<void> putExam(
  Database db, {
  String? questionsHash,
  String? essaysHash,
}) async {
  await db.insert('exams', {
    'id': _exam,
    'data': jsonEncode({
      'id': _exam,
      'questionsHash': questionsHash,
      'essaysHash': essaysHash,
    }),
    'pending': 0,
  });
}

void main() {
  late Database db;
  late FakeRemote remote;
  late List<String> gets;
  late String served;
  late int servedStatus;

  ExamFilesRepository repo({
    Duration? timeout,
    Future<http.Response> Function(http.Request)? handler,
  }) => ExamFilesRepository(
    db: db,
    remote: remote,
    fetchTimeout: timeout,
    client: MockClient(
      handler ??
          (req) async {
            gets.add(req.url.toString());
            if (req.url.path.startsWith('/img/')) {
              return http.Response.bytes([1, 2, 3], 200);
            }
            return http.Response.bytes(utf8.encode(served), servedStatus);
          },
    ),
  );

  setUp(() async {
    db = await FfiDbOpener().open('t1');
    remote = FakeRemote();
    gets = [];
    served = '';
    servedStatus = 200;
  });
  tearDown(() => db.close());

  group('questions / essays', () {
    test('a good file is fetched, verified and cached', () async {
      final f = fileBody('questions', [
        _question(_q1, 1),
        _question(_q2, 2, type: 'essay'),
      ]);
      await putExam(db, questionsHash: f.hash);
      remote.fileHash = f.hash;
      served = f.body;
      final file = await repo().questions(_exam);
      expect(file.hash, f.hash);
      expect(file.questions.map((q) => q.id), [_q1, _q2]);
      final rows = await db.query(LocalTables.examFiles);
      expect(rows.single['hash'], f.hash);
      expect(rows.single['set_name'], 'questions');
    });

    test('the cached file is reused when the hash is unchanged', () async {
      final f = fileBody('questions', [_question(_q1, 1)]);
      await putExam(db, questionsHash: f.hash);
      remote.fileHash = f.hash;
      served = f.body;
      final r = repo();
      await r.questions(_exam);
      final again = await r.questions(_exam);
      expect(again.hash, f.hash);
      expect(remote.urlCalls, ['questions']);
      expect(gets, hasLength(1));
    });

    test('a changed hash on the exam row fetches the new file and drops the '
        'stale one', () async {
      final a = fileBody('questions', [_question(_q1, 1)]);
      final b = fileBody('questions', [_question(_q1, 1), _question(_q2, 2)]);
      await putExam(db, questionsHash: a.hash);
      remote.fileHash = a.hash;
      served = a.body;
      final r = repo();
      await r.questions(_exam);
      await db.update('exams', {
        'data': jsonEncode({'id': _exam, 'questionsHash': b.hash}),
      });
      remote.fileHash = b.hash;
      served = b.body;
      final file = await r.questions(_exam);
      expect(file.questions, hasLength(2));
      final rows = await db.query(LocalTables.examFiles);
      expect(rows.map((x) => x['hash']), [b.hash]);
    });

    test(
      'a tampered body throws ExamFileIntegrityError and is not cached',
      () async {
        final f = fileBody('questions', [_question(_q1, 1)]);
        await putExam(db, questionsHash: f.hash);
        remote.fileHash = f.hash;
        // A question's marks were raised after the hash was computed.
        served = f.body.replaceFirst('"marks":"2.00"', '"marks":"9.00"');
        expect(served, isNot(f.body));
        await expectLater(
          repo().questions(_exam),
          throwsA(isA<ExamFileIntegrityError>()),
        );
        expect(await db.query(LocalTables.examFiles), isEmpty);
      },
    );

    test(
      'a self-consistent file that is not the announced one is refused',
      () async {
        final real = fileBody('questions', [_question(_q1, 1)]);
        final other = fileBody('questions', [
          _question(_q1, 1),
          _question(_q2, 2),
        ]);
        await putExam(db, questionsHash: real.hash);
        remote.fileHash = real.hash;
        // The server (or a proxy) answers another, internally valid file while
        // the signed hash and the exam row still announce the real one.
        served = other.body;
        await expectLater(
          repo().questions(_exam),
          throwsA(isA<ExamFileIntegrityError>()),
        );
        expect(await db.query(LocalTables.examFiles), isEmpty);
      },
    );

    test('a signed hash that differs from the exam row is refused', () async {
      final f = fileBody('questions', [_question(_q1, 1)]);
      await putExam(db, questionsHash: f.hash);
      remote.fileHash = f.hash;
      remote.hashOverride = 'a' * 64;
      served = f.body;
      await expectLater(
        repo().questions(_exam),
        throwsA(isA<ExamFileIntegrityError>()),
      );
      expect(gets, isEmpty);
    });

    test(
      'a stale signed hash is its own error with an honest message',
      () async {
        final f = fileBody('questions', [_question(_q1, 1)]);
        await putExam(db, questionsHash: f.hash);
        remote.fileHash = f.hash;
        remote.hashOverride = 'a' * 64;
        served = f.body;
        Object? err;
        try {
          await repo().questions(_exam);
        } on Object catch (e) {
          err = e;
        }
        expect(err, isA<ExamFileStaleHash>());
        // Still an integrity error for callers, but not the "damaged" line.
        expect(err, isA<ExamFileIntegrityError>());
        final ar = examFilesErrorAr(err!);
        expect(ar, isNot(examFilesErrorAr(const ExamFileIntegrityError('x'))));
        expect(ar, contains('اتعدّل'));
      },
    );

    test('a hung download times out as a NetworkException', () async {
      final f = fileBody('questions', [_question(_q1, 1)]);
      await putExam(db, questionsHash: f.hash);
      remote.fileHash = f.hash;
      await expectLater(
        repo(
          timeout: const Duration(milliseconds: 50),
          handler: (_) => Completer<http.Response>().future,
        ).questions(_exam),
        throwsA(
          isA<NetworkException>().having((e) => e.isTimeout, 'isTimeout', true),
        ),
      );
    });

    test(
      'a dropped connection is a NetworkException, not a raw error',
      () async {
        final f = fileBody('questions', [_question(_q1, 1)]);
        await putExam(db, questionsHash: f.hash);
        remote.fileHash = f.hash;
        await expectLater(
          repo(
            handler: (_) => throw http.ClientException('reset'),
          ).questions(_exam),
          throwsA(isA<NetworkException>()),
        );
      },
    );

    test('a raw SocketException is a NetworkException too', () async {
      final f = fileBody('questions', [_question(_q1, 1)]);
      await putExam(db, questionsHash: f.hash);
      remote.fileHash = f.hash;
      await expectLater(
        repo(
          handler: (_) => throw const SocketException('unreachable'),
        ).questions(_exam),
        throwsA(isA<NetworkException>()),
      );
    });

    test(
      'a body that is not UTF-8 is an integrity error, not a FormatException',
      () async {
        final f = fileBody('questions', [_question(_q1, 1)]);
        await putExam(db, questionsHash: f.hash);
        remote.fileHash = f.hash;
        await expectLater(
          repo(
            handler: (_) async => http.Response.bytes([0xff, 0xfe, 0xfd], 200),
          ).questions(_exam),
          throwsA(isA<ExamFileIntegrityError>()),
        );
        expect(await db.query(LocalTables.examFiles), isEmpty);
      },
    );

    test('a file of another exam under the right hash is refused', () async {
      final f = fileBody('questions', [
        _question(_q1, 1),
      ], examId: '00000000-0000-4000-8000-0000000000f9');
      await putExam(db, questionsHash: f.hash);
      remote.fileHash = f.hash;
      served = f.body;
      await expectLater(
        repo().questions(_exam),
        throwsA(isA<ExamFileIntegrityError>()),
      );
    });

    test(
      'a non-JSON body is an integrity error, a non-200 is a fetch error',
      () async {
        final f = fileBody('questions', [_question(_q1, 1)]);
        await putExam(db, questionsHash: f.hash);
        remote.fileHash = f.hash;
        served = '<html>proxy</html>';
        await expectLater(
          repo().questions(_exam),
          throwsA(isA<ExamFileIntegrityError>()),
        );
        servedStatus = 503;
        await expectLater(
          repo().questions(_exam),
          throwsA(isA<ExamFileFetchError>()),
        );
      },
    );

    test('an exam with no questions hash has no file', () async {
      await putExam(db);
      await expectLater(
        repo().questions(_exam),
        throwsA(isA<ExamFileMissing>()),
      );
      expect(remote.urlCalls, isEmpty);
    });

    test('Arabic text survives the round trip byte for byte', () async {
      final f = fileBody('questions', [_question(_q1, 1)]);
      await putExam(db, questionsHash: f.hash);
      remote.fileHash = f.hash;
      served = f.body;
      final file = await repo().questions(_exam);
      expect(file.questions.first.text, 'سؤال 1');
    });

    test(
      'essays: a 403 or 409 becomes EssaysNotAvailableYet (P3-26g)',
      () async {
        final f = fileBody('essays', [_question(_q2, 2, type: 'essay')]);
        await putExam(db, essaysHash: f.hash);
        for (final status in [403, 409]) {
          remote.essaysError = ApiException(
            status: status,
            code: status == 403 ? 'forbidden' : 'conflict',
            message: 'x',
          );
          await expectLater(
            repo().essays(_exam),
            throwsA(isA<EssaysNotAvailableYet>()),
          );
        }
        expect(
          examFilesErrorAr(const EssaysNotAvailableYet()),
          contains('ينتهي'),
        );
      },
    );

    test(
      'essays: other failures are not turned into the finished message',
      () async {
        final f = fileBody('essays', [_question(_q2, 2, type: 'essay')]);
        await putExam(db, essaysHash: f.hash);
        remote.essaysError = const ApiException(
          status: 404,
          code: 'not_found',
          message: 'x',
        );
        await expectLater(repo().essays(_exam), throwsA(isA<ApiException>()));
      },
    );

    test('essays file is cached under its own set', () async {
      final f = fileBody('essays', [_question(_q2, 2, type: 'essay')]);
      await putExam(db, essaysHash: f.hash);
      remote.fileHash = f.hash;
      served = f.body;
      final file = await repo().essays(_exam);
      expect(file.set, ExamFileSet.essays);
      expect(
        (await db.query(LocalTables.examFiles)).single['set_name'],
        'essays',
      );
    });
  });

  group('readLocal (P3-20)', () {
    test('never touches the network and throws ExamFileMissing', () async {
      final f = fileBody('questions', [_question(_q1, 1)]);
      await putExam(db, questionsHash: f.hash);
      await expectLater(
        repo().readLocal(_exam, ExamFileSet.questions),
        throwsA(isA<ExamFileMissing>()),
      );
      expect(remote.urlCalls, isEmpty);
      expect(gets, isEmpty);
    });

    test('serves the verified cache after a download', () async {
      final f = fileBody('questions', [_question(_q1, 1)]);
      await putExam(db, questionsHash: f.hash);
      remote.fileHash = f.hash;
      served = f.body;
      final r = repo();
      await r.questions(_exam);
      final callsBefore = remote.urlCalls.length;
      final file = await r.readLocal(_exam, ExamFileSet.questions);
      expect(file.hash, f.hash);
      expect(remote.urlCalls.length, callsBefore);
    });

    test(
      'a cache row that no longer matches the hash is dropped, not served',
      () async {
        final f = fileBody('questions', [_question(_q1, 1)]);
        await putExam(db, questionsHash: f.hash);
        await db.insert(LocalTables.examFiles, {
          'hash': f.hash,
          'exam_id': _exam,
          'set_name': 'questions',
          'body': f.body.replaceFirst('"marks":"2.00"', '"marks":"9.00"'),
          'fetched_at': 1,
        });
        await expectLater(
          repo().readLocal(_exam, ExamFileSet.questions),
          throwsA(isA<ExamFileMissing>()),
        );
        expect(await db.query(LocalTables.examFiles), isEmpty);
        expect(remote.urlCalls, isEmpty);
      },
    );

    test('a stale cached hash (the exam row moved on) is missing', () async {
      final a = fileBody('questions', [_question(_q1, 1)]);
      final b = fileBody('questions', [_question(_q1, 1), _question(_q2, 2)]);
      await putExam(db, questionsHash: b.hash);
      await db.insert(LocalTables.examFiles, {
        'hash': a.hash,
        'exam_id': _exam,
        'set_name': 'questions',
        'body': a.body,
        'fetched_at': 1,
      });
      await expectLater(
        repo().readLocal(_exam, ExamFileSet.questions),
        throwsA(isA<ExamFileMissing>()),
      );
    });

    test('a cached questions row is not served as the essays set', () async {
      final f = fileBody('questions', [_question(_q1, 1)]);
      await putExam(db, questionsHash: f.hash, essaysHash: f.hash);
      await db.insert(LocalTables.examFiles, {
        'hash': f.hash,
        'exam_id': _exam,
        'set_name': 'questions',
        'body': f.body,
        'fetched_at': 1,
      });
      await expectLater(
        repo().readLocal(_exam, ExamFileSet.essays),
        throwsA(isA<ExamFileMissing>()),
      );
    });
  });

  group('images', () {
    test('chunks at 300 ids per call, per set', () async {
      final ids = [
        for (var i = 0; i < 650; i++)
          '00000000-0000-4000-8000-${i.toString().padLeft(12, '0')}',
      ];
      remote.knownImages.addAll(ids);
      final out = await repo().images(_exam, ExamFileSet.questions, ids);
      expect(remote.imageCalls.map((c) => c.length), [300, 300, 50]);
      expect(out, hasLength(650));
      await repo().images(_exam, ExamFileSet.essays, [ids.first]);
      // Already cached: no further call for it.
      expect(remote.imageCalls, hasLength(3));
    });

    test(
      'cached images are not fetched again; unknown ids are left out',
      () async {
        remote.knownImages.add(_img);
        final r = repo();
        final first = await r.images(_exam, ExamFileSet.questions, [_img, _q1]);
        expect(first.keys, [_img]);
        expect(first[_img], Uint8List.fromList([1, 2, 3]));
        final calls = remote.imageCalls.length;
        await r.images(_exam, ExamFileSet.questions, [_img]);
        expect(remote.imageCalls.length, calls);
      },
    );

    test(
      'an image that 404s is skipped; an empty id list makes no call',
      () async {
        remote.knownImages.add(_img);
        final r = ExamFilesRepository(
          db: db,
          remote: remote,
          client: MockClient((_) async => http.Response('', 404)),
        );
        expect(await r.images(_exam, ExamFileSet.questions, [_img]), isEmpty);
        remote.imageCalls.clear();
        expect(await r.images(_exam, ExamFileSet.questions, []), isEmpty);
        expect(remote.imageCalls, isEmpty);
      },
    );
  });

  test('answerPhotoUrls chunks at 200 pairs and keys by photo id', () async {
    final refs = [
      for (var i = 0; i < 450; i++)
        AnswerPhotoRef(
          studentId: _q1,
          photoId: '00000000-0000-4000-8000-${i.toString().padLeft(12, '0')}',
        ),
    ];
    final out = await repo().answerPhotoUrls(_exam, refs);
    expect(remote.photoCalls.map((c) => c.length), [200, 200, 50]);
    expect(out, hasLength(450));
    expect(out[refs.first.photoId], startsWith('https://files.test/p/'));
  });
}
