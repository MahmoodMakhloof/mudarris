import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_api/testing.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/data/sync/command_specs.dart';
import 'package:mudarris_teacher/data/sync/outbox.dart';
import 'package:mudarris_teacher/data/sync/photo_upload_queue.dart';
import 'package:mudarris_teacher/data/sync/sync_engine.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../support/ffi_db_opener.dart';

/// Specs whose local effect is a `local_prefs` row keyed by the command id.
Map<String, CommandSpec> testSpecs() => {
  for (final t in const [
    'student.create',
    'student.patch',
    'payment.record',
    'exam_result.approve',
  ])
    t: CommandSpec(
      type: t,
      labelAr: 'اختبار $t',
      applyLocal: (tx, payload, id) async {
        await tx.insert(LocalTables.localPrefs, {
          'key': 'applied:$id',
          'value': t,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      },
    ),
};

const cardChars = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

Map<String, dynamic> studentPayload(int i) => {
  'id': newId(),
  'cardCode': 'ABCDEFG${cardChars[i % cardChars.length]}',
  'name': 'طالب $i',
};

class Harness {
  Harness._(
    this.fake,
    this.db,
    this.outbox,
    this.engine,
    this.photos,
    this.api,
    this.hooks,
  );

  final FakeApi fake;
  final Database db;
  final Outbox outbox;
  final SyncEngine engine;
  final PhotoUploadQueue photos;
  final SyncApi api;
  final ResponseHooks hooks;

  static Future<Harness> create({
    FakeApi? fake,
    String email = FakeApi.ownerEmail,
    String password = FakeApi.ownerPassword,
    Map<String, CommandSpec>? specs,
  }) async {
    final f = fake ?? FakeApi();
    final hooks = ResponseHooks();
    // Wrap the fake client so a test can rewrite the `/sync/commands` answer.
    final wrapped = _HookClient(f.client, hooks);
    final bare = ApiClient(baseUrl: f.baseUrl, http: wrapped);
    final tokens = StaffTokenManager(
      store: MemoryRefreshTokenStore(),
      refresh: StaffAuthApi(bare).refresh,
    );
    final api = ApiClient(baseUrl: f.baseUrl, http: wrapped, tokens: tokens);
    final auth = StaffAuthApi(api, currentRefreshToken: tokens.refreshToken);
    final s = await auth.login(email, password);
    await tokens.setSession(s.tokens);
    final db = await FfiDbOpener().open('t1');
    final outbox = Outbox(
      db,
      specs: specs ?? testSpecs(),
      now: () => f.now,
    );
    final photos = PhotoUploadQueue(
      db: db,
      api: ExamFilesApi(api),
      putClient: f.client,
    );
    final syncApi = SyncApi(api);
    final engine = SyncEngine(
      outbox: outbox,
      db: db,
      api: syncApi,
      photos: photos,
    );
    return Harness._(f, db, outbox, engine, photos, syncApi, hooks);
  }

  Future<List<Map<String, Object?>>> log() =>
      db.query(LocalTables.commandLog, orderBy: 'at, command_id');

  Future<int> effects() async =>
      Sqflite.firstIntValue(
        await db.rawQuery(
          "SELECT count(*) FROM ${LocalTables.localPrefs} WHERE key LIKE 'applied:%'",
        ),
      ) ??
      0;
}

class ResponseHooks {
  /// A request whose body contains this text is answered `400` (a malformed command).
  String? badCommandId;
  Map<String, dynamic> Function(Map<String, dynamic> body)? rewrite;
}

class _HookClient extends http.BaseClient {
  _HookClient(this._inner, this._hooks);

  final http.Client _inner;
  final ResponseHooks _hooks;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final bad = _hooks.badCommandId;
    if (bad != null &&
        request is http.Request &&
        request.url.path.endsWith('/sync/commands') &&
        request.body.contains(bad)) {
      return http.StreamedResponse(
        Stream.value(
          utf8.encode(
            jsonEncode({
              'error': {'code': 'validation_failed', 'message': 'bad'},
            }),
          ),
        ),
        400,
        headers: {'content-type': 'application/json'},
        request: request,
      );
    }
    final res = await _inner.send(request);
    final rewrite = _hooks.rewrite;
    if (rewrite == null || !request.url.path.endsWith('/sync/commands')) {
      return res;
    }
    final full = await http.Response.fromStream(res);
    final body = jsonEncode(rewrite(jsonDecode(full.body) as Map<String, dynamic>));
    return http.StreamedResponse(
      Stream.value(utf8.encode(body)),
      full.statusCode,
      headers: full.headers,
      request: request,
    );
  }
}
