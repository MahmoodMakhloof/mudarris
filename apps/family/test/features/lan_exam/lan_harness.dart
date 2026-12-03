import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_api/testing.dart';
import 'package:mudarris_family/data/db.dart';
import 'package:mudarris_family/data/keyring_store.dart';
import 'package:mudarris_family/features/lan_exam/lan_client.dart';
import 'package:mudarris_family/features/lan_exam/lan_credentials_store.dart';
import 'package:mudarris_family/features/lan_exam/lan_discovery.dart';

import '../../support/ffi_db_opener.dart';

/// The private address the tests pretend the teacher's phone has.
const fakeLanIp = '192.168.43.1';

String b64(List<int> b) => base64Url.encode(b).replaceAll('=', '');

Map<String, Object?> secretsOf(List<int> secret, {int version = 1}) => {
  'current': {'version': version, 'secret': b64(secret)},
  'previous': null,
};

/// Records every request and rewrites [fakeLanIp] to the in-process server.
/// [intercept] can answer a request itself (returns null to pass through).
class LoggingClient extends http.BaseClient {
  LoggingClient(this.inner, this.target);
  final http.Client inner;
  final Uri target;
  final List<({String method, Uri url, String body})> log = [];
  http.Response? Function(http.BaseRequest r, String body)? intercept;

  String get everything =>
      log.map((e) => '${e.method} ${e.url} ${e.body}').join('\n');

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final body = request is http.Request ? request.body : '';
    log.add((method: request.method, url: request.url, body: body));
    final hit = intercept?.call(request, body);
    if (hit != null) {
      return http.StreamedResponse(
        Stream.value(hit.bodyBytes),
        hit.statusCode,
        headers: hit.headers,
      );
    }
    final url = request.url.replace(host: target.host, port: target.port);
    final r = http.Request(request.method, url)
      ..headers.addAll(request.headers)
      ..body = body;
    // Real sockets and their keep-alive timers must not use a test's fake clock.
    return Zone.root.run(() => inner.send(r));
  }
}

class LanHarness {
  late FakeFamilyApi fake;
  late Database db;
  late FakeSecureKv kv;
  late KeyringStore keyring;
  late LanCredentialsStore store;
  late FamilyApi api;
  FakeLanServer? server;
  late LoggingClient lanHttp;
  late LanClient client;
  late KeyEntry entry;
  final delays = <Duration>[];

  /// One student key at tenant `tA`, credentials fetched, a LAN server holding
  /// the right secret (or [serverSecret]) with the student on the roster.
  Future<void> setUp({
    List<int>? serverSecret,
    bool onRoster = true,
    bool fetch = true,
  }) async {
    fake = FakeFamilyApi();
    db = await FfiDbOpener().open();
    kv = FakeSecureKv();
    keyring = KeyringStore(db, kv);
    api = FamilyApi(
      ApiClient(
        baseUrl: Uri.parse('https://mudarris.online/api'),
        http: fake.client,
      ),
    );
    store = LanCredentialsStore(db: db, api: api, keyring: keyring);
    final code = fake.issueCode(
      FamilyScope.student,
      studentId: '35fb7514-0876-43c2-b873-091ac91b1a3a',
      studentName: 'عمر أحمد',
      tenantId: 'tA',
      tenantName: 'أ. سامي',
    );
    entry = await keyring.add(await api.redeem(code), code);
    if (fetch) await store.refresh(entry.entryId);
    server = await FakeLanServer.start(
      tenantId: 'tA',
      secrets: secretsOf(serverSecret ?? fake.lanSecret('tA')),
      roster: onRoster ? [entry.studentId] : [],
    );
    lanHttp = LoggingClient(http.Client(), server!.base);
    client = LanClient(
      http: lanHttp,
      store: store,
      deviceId: LanDeviceId(kv),
      delay: (d) async => delays.add(d),
    );
  }

  LanServer get lan => LanServer(
    ip: fakeLanIp,
    port: server!.base.port,
    tenantId: 'tA',
    examId: server!.examId,
  );

  Future<void> tearDown() async {
    lanHttp.close();
    await server?.close();
    await db.close();
  }
}
