// A LAN exam server over an in-memory database, for the server and sink tests.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/data/repos/exam_files_repository.dart';
import 'package:mudarris_teacher/data/sync/outbox.dart';
import 'package:mudarris_teacher/features/exam_server/data/exam_beacon.dart';
import 'package:mudarris_teacher/features/exam_server/data/exam_server.dart';
import 'package:mudarris_teacher/features/exam_server/data/lan_secret_store.dart';
import 'package:mudarris_teacher/features/exam_server/data/submission_sink.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../support/fake_exams.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_students.dart';
import '../../support/ffi_db_opener.dart';
import '../../support/memory_kv.dart';

const tenant = '00000000-0000-4000-8000-0000000000aa';
const examId = '00000000-0000-4000-8000-0000000000f1';
const group = '00000000-0000-4000-8000-0000000000e1';
const s1 = '00000000-0000-4000-8000-000000000a01';
const s2 = '00000000-0000-4000-8000-000000000a02';
const s3 = '00000000-0000-4000-8000-000000000a03';
const q1 = '00000000-0000-4000-8000-0000000000c1';
const q2 = '00000000-0000-4000-8000-0000000000c2';
const q3 = '00000000-0000-4000-8000-0000000000c3';
const essay1 = '00000000-0000-4000-8000-0000000000c4';
const secret = 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8';

Map<String, dynamic> mcq(String id, int pos, List<int> correct) => {
  'id': id,
  'position': pos,
  'type': 'mcq',
  'isBonus': false,
  'marks': '2.00',
  'difficulty': 'easy',
  'text': 'سؤال $pos',
  'textAr': null,
  'imageId': null,
  'optionCount': 4,
  'options': ['أ$pos', 'ب$pos', 'ج$pos', 'د$pos'],
  'optionsAr': null,
  'optionsInImage': false,
  'explanation': null,
  'explanationImageId': null,
  'correctOptions': correct,
  'acceptedAnswers': null,
  'cancelled': false,
};

Map<String, dynamic> numeric(String id, int pos, List<String> accepted) => {
  ...mcq(id, pos, const []),
  'type': 'numeric',
  'optionCount': null,
  'options': null,
  'correctOptions': null,
  'acceptedAnswers': accepted,
};

Map<String, dynamic> essay(String id, int pos) => {
  'id': id,
  'position': pos,
  'type': 'essay',
  'isBonus': false,
  'marks': '4.00',
  'difficulty': 'medium',
  'text': 'اشرح',
  'textAr': null,
  'imageId': null,
  'optionCount': null,
  'options': null,
  'optionsAr': null,
  'optionsInImage': false,
  'explanation': null,
  'explanationImageId': null,
  'cancelled': false,
};

ExamQuestionFile fileOf(String set, List<Map<String, dynamic>> qs) {
  final core = {'examId': examId, 'set': set, 'questions': qs};
  return ExamQuestionFile.fromJson({
    ...core,
    'hash': ExamQuestionFile.hashOf(core),
  });
}

/// Serves question files from memory; [readLocal] never touches a network.
class FakeFiles implements ExamFilesAccess {
  FakeFiles(this.files);

  final Map<ExamFileSet, ExamQuestionFile> files;

  @override
  Future<ExamQuestionFile> readLocal(String examId, ExamFileSet set) async =>
      files[set] ?? (throw ExamFileMissing(examId, set));

  @override
  Future<ExamQuestionFile> questions(String examId) =>
      throw StateError('the server must not use the network path');

  @override
  Future<ExamQuestionFile> essays(String examId) =>
      throw StateError('the server must not use the network path');

  @override
  Future<Map<String, Uint8List>> images(
    String examId,
    ExamFileSet set,
    Iterable<String> imageIds,
  ) => throw StateError('the server must not use the network path');

  @override
  Future<Map<String, String>> answerPhotoUrls(
    String examId,
    List<AnswerPhotoRef> photos,
  ) => throw StateError('the server must not use the network path');
}

/// `packages/<name>/<file>` as the app bundles it, read from the package here.
Future<ByteData> readPackageAsset(String key) async =>
    ByteData.sublistView(await File('../../$key').readAsBytes());

class Clock {
  DateTime now = DateTime.utc(2026, 12, 3, 10);
  DateTime call() => now;
  void advance(Duration d) => now = now.add(d);
}

class LanEnv {
  late Database db;
  late Outbox outbox;
  late MemoryKv kv;
  late FakeFiles files;
  final clock = Clock();
  ExamServer? server;
  final client = http.Client();

  static Future<LanEnv> create({
    bool shuffleOptions = false,
    bool essays = false,
    String status = 'running',
    bool allowBack = true,
    List<String> showWrong = const [],
    bool withFiles = true,
  }) async {
    final e = LanEnv();
    e.db = await FfiDbOpener().open('lan');
    e.outbox = Outbox(e.db);
    e.kv = MemoryKv();
    final questions = [
      mcq(q1, 1, [1]),
      mcq(q2, 2, [0]),
      numeric(q3, 3, ['5']),
    ];
    final essayQs = [essay(essay1, 4)];
    e.files = FakeFiles({
      if (withFiles) ExamFileSet.questions: fileOf('questions', questions),
      if (withFiles && essays) ExamFileSet.essays: fileOf('essays', essayQs),
    });
    final exam = {
      ...examJson(
        examId,
        status: status,
        questionCount: essays ? 4 : 3,
        essayCount: essays ? 1 : 0,
      ),
      'shuffleOptions': shuffleOptions,
      'allowBack': allowBack,
      'showWrongAnswersStudentIds': showWrong,
      'questionsHash': e.files.files[ExamFileSet.questions]?.hash ?? 'a' * 64,
      'essaysHash': essays ? e.files.files[ExamFileSet.essays]?.hash : null,
    };
    await e.db.insert('exams', feedTableFor('exams')!.toRow(examId, exam));
    await e.db.insert(
      'teacher_profiles',
      feedTableFor(
        'teacher_profiles',
      )!.toRow(tenant, {...profileJson(), 'id': tenant}),
    );
    for (final (id, name, code, g) in [
      (s1, 'منى', 'AAAA1111', group),
      (s2, 'كريم', 'BBBB2222', group),
      (s3, 'هدى', 'CCCC3333', null),
    ]) {
      await e.db.insert(
        'students',
        feedTableFor(
          'students',
        )!.toRow(id, studentJson(id, name: name, cardCode: code, groupId: g)),
      );
    }
    await LanSecretStore(e.kv, tenant).save(
      LanSecretInfo.fromJson({
        'current': {'version': 1, 'secret': secret},
        'previous': null,
      }),
    );
    return e;
  }

  ExamServer newServer({
    Duration endGrace = Duration.zero,
    SubmissionSink? sink,
  }) {
    final s = ExamServer(
      db: db,
      outbox: outbox,
      sink: sink,
      files: files,
      secretStore: (t) => LanSecretStore(kv, t),
      loadAsset: (p) => File(p).readAsString(),
      loadBytes: readPackageAsset,
      beacon: ExamBeacon(port: 45999),
      ports: const [0],
      bindAddress: InternetAddress.loopbackIPv4,
      now: clock.call,
      endExamGrace: endGrace,
      tickInterval: const Duration(hours: 1),
      maintenanceInterval: const Duration(hours: 1),
      snapshotInterval: const Duration(hours: 1),
    );
    server = s;
    return s;
  }

  Future<ExamServer> start({Duration endGrace = Duration.zero}) async {
    final s = newServer(endGrace: endGrace);
    await s.start(examId);
    return s;
  }

  String get base => 'http://127.0.0.1:${server!.port}';

  Future<http.Response> get(String path, {Map<String, String>? headers}) =>
      client.get(Uri.parse('$base$path'), headers: headers);

  Future<http.Response> post(
    String path,
    Object body, {
    Map<String, String>? headers,
  }) => client.post(
    Uri.parse('$base$path'),
    headers: {'Content-Type': 'application/json', ...?headers},
    body: jsonEncode(body),
  );

  Future<String> challenge() async =>
      (jsonDecode((await get('/auth/challenge')).body) as Map)['nonce']
          as String;

  /// The Family kiosk's answer to a challenge (docs/LAN_EXAM_PROTOCOL.md).
  Map<String, dynamic> kioskBody(
    String studentId,
    String nonce, {
    String device = 'dev-1',
    int version = 1,
    String? response,
  }) {
    final ticket = lanTicket(
      secretB64url: secret,
      version: 1,
      studentId: studentId,
    );
    return {
      'studentId': studentId,
      'ticketVersion': version,
      'deviceId': device,
      'nonce': nonce,
      'response':
          response ??
          lanAuthResponse(
            ticketHex: ticket,
            examId: examId,
            nonce: nonce,
            deviceId: device,
          ),
    };
  }

  /// Logs a student in and returns the session token.
  Future<String> login(String studentId, {String device = 'dev-1'}) async {
    final r = await post(
      '/auth',
      kioskBody(studentId, await challenge(), device: device),
    );
    expectOk(r);
    return (jsonDecode(r.body) as Map)['session'] as String;
  }

  void expectOk(http.Response r) {
    if (r.statusCode != 200) {
      throw StateError('HTTP ${r.statusCode}: ${r.body}');
    }
  }

  Future<List<Map<String, dynamic>>> submits() async => [
    for (final e in await outbox.pending())
      if (e.type == 'exam_result.submit') e.payloadMap,
  ];

  Future<void> dispose() async {
    client.close();
    await server?.stop();
    await db.close();
  }
}
