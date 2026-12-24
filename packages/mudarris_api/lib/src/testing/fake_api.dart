import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../auth/auth_models.dart';
import '../auth/staff_auth_api.dart';
import '../auth/staff_token_manager.dart';
import '../core/canonical_json.dart';
import '../core/money.dart';
import '../http/api_client.dart';
import '../ids/codes.dart';
import '../ids/ids.dart';
import '../staff/access_codes_api.dart';
import 'fake_socket_server.dart';
import 'fake_sync_server.dart';

/// A staff user of the fake tenant.
class FakeStaffUser {
  FakeStaffUser({
    required this.id,
    required this.email,
    required this.password,
    required this.displayName,
    required this.role,
    required this.perms,
    this.mustChangePassword = false,
  });

  final String id;
  final String email;
  String password;
  final String displayName;
  String role;
  List<String> perms;
  bool mustChangePassword;

  /// `active` or `disabled`.
  String status = 'active';

  FakeActor get actor =>
      FakeActor(userId: id, role: role, perms: perms.toSet());

  Map<String, Object?> toJson() => {
    'id': id,
    'email': email,
    'displayName': displayName,
    'role': role,
    'permissions': perms,
    'status': status,
  };
}

/// An in-memory refresh-token store for tests.
class MemoryRefreshTokenStore implements RefreshTokenStore {
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String refreshToken) async => value = refreshToken;

  @override
  Future<void> delete() async => value = null;
}

/// A signed-in client stack over a [FakeApi]: the real `ApiClient`, `StaffAuthApi` and
/// `StaffTokenManager` (single-flight refresh), backed by a [MemoryRefreshTokenStore].
class FakeSession {
  FakeSession._(this.api, this.auth, this.tokens, this.store, this.session);

  final ApiClient api;
  final StaffAuthApi auth;
  final StaffTokenManager tokens;
  final MemoryRefreshTokenStore store;

  /// The login answer.
  final StaffSession session;
}

class _Refresh {
  _Refresh(this.userId, this.family);
  final String userId;
  final String family;
  bool rotated = false;
  bool revoked = false;
}

class _SignedObject {
  _SignedObject(
    this.key,
    this.method,
    this.expiresAt, {
    this.contentType,
    this.bytes,
  });
  final String key;
  final String method;
  final DateTime expiresAt;
  final String? contentType;
  final int? bytes;
}

class _Alert {
  _Alert(this.id, this.kind, this.title, this.body, this.data, this.createdAt);
  final String id;
  final String kind;
  final String title;
  final String body;
  final Map<String, Object?> data;
  final String createdAt;
  bool seen = false;
}

class _Device {
  _Device(
    this.id,
    this.studentId,
    this.scope,
    this.deviceName,
    this.lastSeenAt,
  );
  final String id;
  final String studentId;
  final AccessScope scope;
  final String? deviceName;
  final String? lastSeenAt;
  String? revokedAt;
}

class _Failure {
  _Failure(
    this.route,
    this.remaining,
    this.status,
    this.throwError,
    this.delay,
  );
  final String? route;
  int remaining;
  final int? status;
  final Object? throwError;
  final Duration? delay;

  bool matches(String method, String path) {
    final r = route;
    if (r == null) return true;
    final target = r.startsWith('/') ? path : '$method $path';
    if (r.endsWith('*')) return target.startsWith(r.substring(0, r.length - 1));
    return target == r;
  }
}

/// `apps/api/src/permissions/permission.enum.ts` `ALL_PERMISSIONS`, in enum order.
const List<String> kFakeAllPermissions = [
  'view_students',
  'edit_students',
  'delete_students',
  'view_groups',
  'edit_groups',
  'view_invoices',
  'edit_invoices',
  'collect_payments',
  'view_payments',
  'view_exams',
  'create_exams',
  'run_exams',
  'view_results',
  'grade_exams',
  'mark_attendance',
  'view_attendance',
  'mark_homework',
  'view_homework',
  'send_whatsapp',
  'view_reports',
  'manage_employees',
  'manage_settings',
  'manage_backup',
  'manage_access_codes',
];

/// `apps/api/src/permissions/role-presets.ts` `ROLE_PRESETS` (the owner has everything and
/// is not a staff role).
const Map<String, List<String>> kFakeRolePresets = {
  'supervisor': kFakeAllPermissions,
  'cashier': [
    'view_students',
    'view_groups',
    'view_invoices',
    'view_payments',
    'edit_invoices',
    'collect_payments',
    'mark_attendance',
    'view_attendance',
    'mark_homework',
    'view_homework',
    'send_whatsapp',
  ],
  'assistant': [
    'view_students',
    'view_groups',
    'view_invoices',
    'view_payments',
    'view_exams',
    'view_results',
    'mark_attendance',
    'view_attendance',
    'mark_homework',
    'view_homework',
    'send_whatsapp',
  ],
};

/// The error `code` the API sends for a bare HTTP [status] (`all-exceptions.filter.ts`
/// `STATUS_CODES`; 400 is `validation_failed` as `parseBody` sends it; any 5xx is the
/// filter's `internal_error`).
String fakeErrorCode(int status) => switch (status) {
  400 => 'validation_failed',
  401 => 'unauthorized',
  403 => 'forbidden',
  404 => 'not_found',
  405 => 'method_not_allowed',
  409 => 'conflict',
  413 => 'payload_too_large',
  429 => 'rate_limited',
  >= 500 => 'internal_error',
  _ => 'error',
};

/// The in-memory staff API the Teacher app's widget and integration tests run against.
///
/// [client] is a `MockClient` that answers every route under [baseUrl] (default
/// `https://mudarris.online/api`, ruling X1) plus the fake signed-URL host
/// [signedHost]. Nothing touches the network. The sync engine is [sync]
/// (see `FakeSyncServer` for which API behaviours it mirrors); [socket] is the optional
/// WebSocket nudge server ([start] binds one on loopback; the plain constructor has none,
/// for widget tests that cannot do real I/O).
///
/// Auth mirrors `apps/api/src/auth`: access tokens are opaque and live until
/// [expireAccess]; refresh tokens rotate single-use; presenting a rotated or revoked
/// refresh token revokes its whole family and answers `401 token_reused`; an unknown one is
/// `401 invalid_token`. Every route except login/refresh/logout/password-reset needs
/// `Authorization: Bearer <current access>` (`401 unauthorized` otherwise); while
/// `mustChangePassword` is set every route but change-password is `403 must_change_password`.
class FakeApi {
  FakeApi({Uri? baseUrl, DateTime Function()? clock, this.socket})
    : baseUrl = baseUrl ?? Uri.parse('https://mudarris.online/api'),
      _clockArg = clock {
    sync = FakeSyncServer(tenantId: tenantId, clock: () => _clock());
    _users[ownerId] = FakeStaffUser(
      id: ownerId,
      email: ownerEmail,
      password: ownerPassword,
      displayName: 'المالك',
      role: 'owner',
      perms: const [],
    );
    sync.onHead = (head) {
      final s = socket;
      if (s == null) return;
      s.head = head;
      s.pushChanges(head);
    };
    final s = socket;
    if (s != null) s.acceptToken = (t) => _access.containsKey(t);
  }

  /// A fake with a [FakeSocketServer] bound on loopback. Call [close] when done.
  static Future<FakeApi> start({
    Uri? baseUrl,
    DateTime Function()? clock,
  }) async {
    final socket = await FakeSocketServer.start();
    return FakeApi(baseUrl: baseUrl, clock: clock, socket: socket);
  }

  static const tenantId = '0193a1b2-0000-7000-8000-000000000002';
  static const tenantName = 'سنتر الاختبار';
  static const ownerId = '0193a1b2-0000-7000-8000-000000000800';
  static const ownerEmail = 'owner@mudarris.test';
  static const ownerPassword = 'owner-pass-1';

  /// Host of the fake signed URLs (question files, images, uploads).
  static const signedHost = 'storage.mudarris.test';

  final Uri baseUrl;
  final FakeSocketServer? socket;
  late final FakeSyncServer sync;

  /// The fixed instant the fake starts at when no `clock` is given; tests move it with
  /// [setNow] / [advance]. The fake never reads the wall clock.
  static final DateTime defaultNow = DateTime.utc(2026, 12, 1, 10);

  final DateTime Function()? _clockArg;
  DateTime _fixedNow = defaultNow;
  late final DateTime Function() _clock = _clockArg ?? () => _fixedNow;

  /// The fake's current time.
  DateTime get now => _clock();

  /// Sets the fixed clock (only without an injected `clock`).
  void setNow(DateTime t) {
    if (_clockArg != null) throw StateError('FakeApi uses an injected clock');
    _fixedNow = t.toUtc();
  }

  /// Moves the fixed clock forward (only without an injected `clock`).
  void advance(Duration d) => setNow(_fixedNow.add(d));

  final List<_Failure> _failures = [];
  bool _offline = false;

  late final http.Client client = MockClient(_handle);

  final Map<String, FakeStaffUser> _users = {};
  final Map<String, String> _access = {};
  final Map<String, _Refresh> _refresh = {};
  final Map<String, Set<String>> _pushTokens = {};
  final Random _random = Random(7);
  int _tokenCounter = 0;

  /// Successful `POST /auth/refresh` calls.
  int refreshCount = 0;

  /// False: a server that sends no mail yet, so nobody is told to wait for one.
  bool sendsMail = true;

  /// Emails passed to `POST /auth/password-reset/request`.
  final List<String> passwordResetRequests = [];

  /// `"<METHOD> <path below the base>"` of every request, signed URLs included.
  final List<String> requests = [];

  /// The raw body of every `POST /sync/commands` (for byte-for-byte resend checks).
  final List<String> commandBodies = [];

  /// Bytes PUT to signed upload URLs, by object key.
  final Map<String, Uint8List> uploads = {};

  /// Slugs owned by other tenants (`409 slug_taken`).
  final Set<String> takenSlugs = {};

  /// The pictures of the teacher's page, by `logo` and `cover`.
  final Map<String, ({Uint8List bytes, String type, String version})> media =
      {};
  String? _slug;

  /// The fake tenant's billing state served by `/billing/*` (tests mutate it directly).
  /// `status` is a `SubStatus` wire string; `maxStudents: null` = unlimited.
  Map<String, Object?> billing = {
    'status': 'trial',
    'planCode': 'pro',
    'planName': 'محترف',
    'interval': 'month',
    'trialEndsAt': '2099-01-01T00:00:00.000Z',
    'currentPeriodEnd': null,
    'pastDueSince': null,
    'daysLeft': 30,
    'autoRenew': false,
    'cancelAtPeriodEnd': false,
    'paymentMethod': null,
    'creditMonths': 0,
    'usage': {'students': 0, 'assistants': 0},
    'limits': {'maxStudents': 400, 'maxAssistants': 5},
  };

  final Map<String, _SignedObject> _signed = {};
  final Map<String, Uint8List> _objects = {};
  final Map<String, Map<String, String>> _examFiles =
      {}; // examId -> set -> object key
  final Map<String, Map<String, String>> _examImages =
      {}; // '$examId|$set' -> imageId -> key
  final List<_Alert> _alerts = [];
  final List<Map<String, Object?>> _activity = [];
  final List<_Device> _devices = [];
  final List<Map<String, Object?>> _lanSecrets = [];

  /// Closes the socket server, if any.
  Future<void> close() async => socket?.close();

  // ------------------------------------------------------------------ test controls

  /// Adds a staff user of this tenant (permissions default to the role's preset). Returns
  /// the user id.
  String addStaff({
    required String email,
    required String password,
    String displayName = 'موظف',
    String role = 'assistant',
    List<String>? perms,
    bool mustChangePassword = false,
  }) {
    final id = newId();
    _users[id] = FakeStaffUser(
      id: id,
      email: email,
      password: password,
      displayName: displayName,
      role: role,
      perms: List.of(perms ?? kFakeRolePresets[role] ?? const []),
      mustChangePassword: mustChangePassword,
    );
    return id;
  }

  FakeStaffUser? user(String id) => _users[id];

  /// Every access token issued so far stops working (`401 unauthorized`), as at the 15 min
  /// expiry; sockets authenticated with them are closed `4401` like the gateway does at `exp`.
  void expireAccess() {
    _access.clear();
    socket?.closeWith(4401);
  }

  /// The push tokens registered by [userId].
  Set<String> pushTokensOf(String userId) => {...?_pushTokens[userId]};

  void failNextCommands(int status, {bool afterApplying = false}) =>
      sync.failNextCommands(status, afterApplying: afterApplying);
  void retryFromIndex(int i) => sync.retryFromIndex(i);
  void setPermsKey(String key) => sync.setPermsKey(key);
  void resetServer() => sync.resetServer();
  String seedEntity(String entity, Map<String, dynamic> data) =>
      sync.seedEntity(entity, data);

  /// Records a payment through the real `payment.record` path (see
  /// `FakeSyncServer.seedPayment`). Returns the event id.
  String seedPayment(
    String studentId,
    String month,
    String amount, {
    DateTime? clientTs,
    String method = 'cash',
  }) => sync.seedPayment(
    studentId,
    month,
    amount,
    clientTs: clientTs,
    method: method,
  );

  /// While [offline], every request (signed URLs included) throws
  /// `http.ClientException`, as a dead connection does.
  void setOffline(bool offline) => _offline = offline;

  /// The next [times] requests matching [route] fail before anything is applied:
  /// - [route]: `null` = any request; `"POST /sync/commands"` (method and path below the base
  ///   URL), `"/sync/changes"` (any method), or a prefix ending in `*` (`"/exams/*"`);
  ///   signed URLs match `"/o/*"`;
  /// - [delay]: wait first (with neither [status] nor [throwError], the request then succeeds);
  /// - [throwError]: thrown from the client (`http.ClientException`, `TimeoutException`, ...);
  /// - [status]: answered with the API's error envelope and code for that status
  ///   ([fakeErrorCode]); 502/503/504 answer an empty body, as the reverse proxy does.
  void failNext({
    String? route,
    int times = 1,
    int? status,
    Object? throwError,
    Duration? delay,
  }) {
    if (times < 1) throw ArgumentError.value(times, 'times');
    _failures.add(_Failure(route, times, status, throwError, delay));
  }

  /// Logs in with the real client stack. Throws `ApiException` like the app would see.
  Future<FakeSession> signIn({
    String email = ownerEmail,
    String password = ownerPassword,
  }) async {
    final store = MemoryRefreshTokenStore();
    late final StaffTokenManager tokens;
    final bare = ApiClient(baseUrl: baseUrl, http: client);
    final refreshApi = StaffAuthApi(bare);
    tokens = StaffTokenManager(store: store, refresh: refreshApi.refresh);
    final api = ApiClient(baseUrl: baseUrl, http: client, tokens: tokens);
    final auth = StaffAuthApi(api, currentRefreshToken: tokens.refreshToken);
    final session = await auth.login(email, password);
    await tokens.setSession(session.tokens);
    return FakeSession._(api, auth, tokens, store, session);
  }

  /// Stores an exam question/essay file (`set` = `questions` or `essays`) and returns its
  /// hash: sha256 hex of the canonical JSON of `{examId, set, questions}` (docs "Exam
  /// question files"). An existing `exams` row gets the matching `questionsHash`/`essaysHash`.
  String setExamFile(
    String examId,
    String set,
    List<Map<String, dynamic>> questions,
  ) {
    final id = examId.toLowerCase();
    final body = {'examId': id, 'set': set, 'questions': questions};
    final hash = sha256.convert(utf8.encode(canonicalJson(body))).toString();
    final bytes = utf8.encode(canonicalJson({...body, 'hash': hash}));
    final key = 't/$tenantId/exams/$id/$set-$hash.json';
    _objects[key] = Uint8List.fromList(bytes);
    _examFiles.putIfAbsent(id, () => {})[set] = key;
    final exam = sync.row('exams', id);
    if (exam != null) {
      sync.seedEntity('exams', {
        ...exam,
        set == 'essays' ? 'essaysHash' : 'questionsHash': hash,
        if (set == 'questions') 'questionCount': questions.length,
      });
    }
    return hash;
  }

  /// Stores an image referenced by an exam file set.
  void setExamImage(
    String examId,
    String set,
    String imageId,
    List<int> bytes,
  ) {
    final key = 't/$tenantId/exams/${examId.toLowerCase()}/images/$imageId';
    _objects[key] = Uint8List.fromList(bytes);
    _examImages.putIfAbsent('${examId.toLowerCase()}|$set', () => {})[imageId] =
        key;
  }

  /// Adds a family device signed in for [studentId]. Returns the device id.
  String seedFamilyDevice(
    String studentId, {
    AccessScope scope = AccessScope.parent,
    String? deviceName,
    String? lastSeenAt,
  }) {
    final id = newId();
    _devices.add(
      _Device(id, studentId.toLowerCase(), scope, deviceName, lastSeenAt),
    );
    return id;
  }

  /// Adds a staff alert (newest last). Returns its id.
  String addAlert({
    required String kind,
    required String title,
    required String body,
    Map<String, Object?> data = const {},
  }) {
    final id = newId();
    _alerts.add(_Alert(id, kind, title, body, data, _iso(_clock())));
    return id;
  }

  /// Adds an entry to the log of who did what (newest last), with the facts of [entry] over nulls. Returns its id.
  String addActivity(Map<String, Object?> entry) {
    final id = newId();
    _activity.add({
      'id': id,
      'at': _iso(_clock()),
      'topic': 'money',
      for (final k in const [
        'actor', 'about', 'exam', 'month', 'amount', 'from', 'to', 'note', //
        'detail', 'terms',
      ])
        k: null,
      ...entry,
    });
    return id;
  }

  // ------------------------------------------------------------------ dispatch

  static String _iso(DateTime t) => t.toUtc().toIso8601String();

  static http.Response _json(
    Object? body, [
    int status = 200,
    Map<String, String>? headers,
  ]) => http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    status,
    headers: {'content-type': 'application/json; charset=utf-8', ...?headers},
  );

  static http.Response _empty([int status = 204]) => http.Response('', status);

  /// The API's error envelope; 502/503/504 come from the reverse proxy with no body.
  static http.Response _error(int status, String code, String message) =>
      const {502, 503, 504}.contains(status)
      ? http.Response('', status)
      : _json({
          'error': {'code': code, 'message': message},
        }, status);

  Future<http.Response> _handle(http.Request req) async {
    final signed = req.url.host == signedHost;
    final base = baseUrl.pathSegments.where((s) => s.isNotEmpty).toList();
    final segs = req.url.pathSegments.where((s) => s.isNotEmpty).toList();
    final under =
        !signed &&
        req.url.host == baseUrl.host &&
        segs.length >= base.length &&
        List.generate(base.length, (i) => segs[i] == base[i]).every((x) => x);
    final path = under ? segs.sublist(base.length) : segs;
    final relative = '/${path.join('/')}';
    requests.add('${req.method} ${signed ? req.url.path : relative}');
    if (_offline) {
      throw http.ClientException('FakeApi is offline', req.url);
    }
    final failure = _takeFailure(req.method, relative);
    if (failure != null) {
      final delay = failure.delay;
      if (delay != null) await Future<void>.delayed(delay);
      final error = failure.throwError;
      if (error != null) throw error;
      final status = failure.status;
      if (status != null) {
        return _error(status, fakeErrorCode(status), 'Injected failure');
      }
    }
    if (signed) return _signedRequest(req);
    if (!under) return _error(404, 'not_found', 'Not found');
    try {
      return await _route(req, path);
    } on FakeHttpError catch (e) {
      return _error(e.status, e.code, e.message);
    }
  }

  _Failure? _takeFailure(String method, String path) {
    for (final f in _failures) {
      if (!f.matches(method, path)) continue;
      if (--f.remaining == 0) _failures.remove(f);
      return f;
    }
    return null;
  }

  Object? _body(http.Request req) {
    if (req.bodyBytes.isEmpty) return null;
    try {
      return jsonDecode(utf8.decode(req.bodyBytes));
    } on FormatException {
      throw FakeHttpError(400, 'validation_failed', 'Body is not JSON');
    }
  }

  Map<String, dynamic> _obj(http.Request req) {
    final b = _body(req);
    if (b is Map<String, dynamic>) return b;
    throw FakeHttpError(400, 'validation_failed', 'Body must be an object');
  }

  /// The signed-in user, from `Authorization: Bearer <access>` (jwt.guard.ts).
  FakeStaffUser _auth(http.Request req, {bool allowMustChange = false}) {
    final h = req.headers['authorization'] ?? req.headers['Authorization'];
    final token = (h != null && h.startsWith('Bearer '))
        ? h.substring(7).trim()
        : null;
    if (token == null) {
      throw FakeHttpError(401, 'unauthorized', 'Missing access token');
    }
    final userId = _access[token];
    if (userId == null) {
      throw FakeHttpError(
        401,
        'unauthorized',
        'Invalid or expired access token',
      );
    }
    final u = _users[userId]!;
    if (u.status != 'active') {
      throw FakeHttpError(401, 'unauthorized', 'Account is not active');
    }
    if (u.mustChangePassword && !allowMustChange) {
      throw FakeHttpError(
        403,
        'must_change_password',
        'Password change required',
      );
    }
    return u;
  }

  static void _ownerOnly(FakeStaffUser u) {
    if (u.role != 'owner') throw FakeHttpError(403, 'forbidden', 'Owner only');
  }

  static void _need(FakeStaffUser u, List<String> anyOf) {
    if (u.role == 'owner' || anyOf.any(u.perms.contains)) return;
    throw FakeHttpError(403, 'forbidden', 'Missing permission');
  }

  Future<http.Response> _route(http.Request req, List<String> p) async {
    final m = req.method;
    final route = p.join('/');
    switch ((m, p)) {
      case ('POST', ['auth', 'login']):
        return _login(_obj(req));
      case ('POST', ['auth', 'refresh']):
        return _refreshRoute(_obj(req));
      case ('POST', ['auth', 'logout']):
        return _logout(_obj(req));
      case ('POST', ['auth', 'change-password']):
        return _changePassword(_auth(req, allowMustChange: true), _obj(req));
      case ('GET', ['auth', 'me']):
        final u = _auth(req);
        return _json({
          'sub': u.id,
          'tid': tenantId,
          'role': u.role,
          'perms': u.perms,
        });
      case ('POST', ['auth', 'password-reset', 'request']):
        final email = _obj(req)['email'];
        if (email is String && sendsMail) passwordResetRequests.add(email);
        return _json({'status': sendsMail ? 'sent' : 'email_off'}, 202);
      case ('GET', ['public', 't', final slug, 'media', final kind]):
        final m = slug == _slug ? media[kind] : null;
        if (m == null) throw FakeHttpError(404, 'not_found', 'No picture');
        return http.Response.bytes(
          m.bytes,
          200,
          headers: {'content-type': m.type},
        );
    }

    final u = _auth(req);
    switch ((m, p)) {
      case ('POST', ['sync', 'commands']):
        if (req.bodyBytes.length > 512 * 1024) {
          throw FakeHttpError(413, 'payload_too_large', 'Body over 512 KB');
        }
        commandBodies.add(utf8.decode(req.bodyBytes));
        return _json(sync.postCommands(_body(req), u.actor));
      case ('GET', ['sync', 'changes']):
        final q = req.url.queryParameters;
        final after = int.tryParse(q['after'] ?? '0');
        final limit = int.tryParse(q['limit'] ?? '500');
        if (after == null ||
            after < 0 ||
            limit == null ||
            limit < 1 ||
            limit > 1000) {
          throw FakeHttpError(400, 'validation_failed', 'Bad after/limit');
        }
        return _json(sync.changes(after: after, limit: limit, actor: u.actor));

      case ('GET', ['students', final s, 'access-codes']):
        _need(u, ['manage_access_codes']);
        final codes = _codes(s);
        return _json({
          'parent': formatAccessCode(codes['parent']!),
          'student': formatAccessCode(codes['student']!),
        });
      case (
        'POST',
        ['students', final s, 'access-codes', final scope, 'rotate'],
      ):
        _need(u, ['manage_access_codes']);
        final codes = _codes(s);
        if (scope != 'parent' && scope != 'student') {
          throw FakeHttpError(400, 'validation_failed', 'Bad scope');
        }
        codes[scope] = FakeSyncServer.newAccessCodeRaw();
        final now = _iso(_clock());
        for (final d in _devices) {
          if (d.studentId == s.toLowerCase() && d.scope.name == scope) {
            d.revokedAt ??= now;
          }
        }
        return _json({'code': formatAccessCode(codes[scope]!)});
      case ('GET', ['students', final s, 'devices']):
        _need(u, ['manage_access_codes']);
        _codes(s);
        return _json([
          for (final d in _devices.where((d) => d.studentId == s.toLowerCase()))
            {
              'id': d.id,
              'scope': d.scope.name,
              'device_name': d.deviceName,
              'last_seen_at': d.lastSeenAt,
              'revoked_at': d.revokedAt,
            },
        ]);
      case ('DELETE', ['students', final s, 'devices', final id]):
        _need(u, ['manage_access_codes']);
        final d = _devices
            .where(
              (d) =>
                  d.studentId == s.toLowerCase() &&
                  d.id == id &&
                  d.revokedAt == null,
            )
            .firstOrNull;
        if (d == null) throw FakeHttpError(404, 'not_found', 'Unknown device');
        d.revokedAt = _iso(_clock());
        return _empty();

      case ('GET', ['staff']):
        _need(u, ['manage_employees']);
        return _json([for (final x in _users.values) x.toJson()]);
      case ('POST', ['staff']):
        _need(u, ['manage_employees']);
        return _createStaff(u, _obj(req));
      case ('POST', ['staff', final id, 'password']):
        _need(u, ['manage_employees']);
        return _newStaffPassword(u, id);
      case ('PATCH', ['staff', final id]):
        _need(u, ['manage_employees']);
        return _updateStaff(u, id, _obj(req));

      case ('GET', ['activity']):
        _need(u, ['manage_employees']);
        return _listActivity(u, req.url.queryParameters);

      case ('GET', ['alerts']):
        return _listAlerts(req.url.queryParameters);
      case ('POST', ['alerts', 'seen']):
        final upTo = _obj(req)['upTo'];
        final i = _alerts.indexWhere((a) => a.id == upTo);
        if (i < 0) throw FakeHttpError(404, 'not_found', 'Unknown alert');
        for (var k = 0; k <= i; k++) {
          _alerts[k].seen = true;
        }
        return _empty();

      case ('GET', ['exams', 'lan-secret']):
        _need(u, ['run_exams']);
        if (_lanSecrets.isEmpty) _lanSecrets.add(_newSecret(1));
        return _lanSecretAnswer(withSecrets: true);
      case ('POST', ['exams', 'lan-secret', 'rotate']):
        _need(u, ['manage_settings']);
        if (_lanSecrets.isEmpty) _lanSecrets.add(_newSecret(1));
        final cur = _lanSecrets.last;
        cur['validUntil'] = _iso(_clock().add(const Duration(hours: 24)));
        _lanSecrets.add(_newSecret((cur['version'] as int) + 1));
        return _lanSecretAnswer(
          withSecrets: u.role == 'owner' || u.perms.contains('run_exams'),
        );
      case ('GET', ['exams', final id, 'questions-url']):
        _need(u, ['run_exams', 'create_exams']);
        return _fileUrl(id, 'questions');
      case ('GET', ['exams', final id, 'essays-url']):
        _need(u, ['grade_exams', 'run_exams', 'create_exams']);
        final alone =
            u.role != 'owner' &&
            !u.perms.contains('run_exams') &&
            !u.perms.contains('create_exams');
        if (alone && sync.row('exams', id)?['status'] != 'finished') {
          throw FakeHttpError(
            403,
            'forbidden',
            'Essays open to graders once finished',
          );
        }
        return _fileUrl(id, 'essays');
      case ('POST', ['exams', final id, 'image-urls']):
        _need(u, ['run_exams', 'create_exams', 'grade_exams']);
        return _imageUrls(id, req.url.queryParameters['set'], _obj(req));
      case ('POST', ['exams', final id, 'answer-photos', 'upload-urls']):
        _need(u, ['run_exams', 'grade_exams']);
        return _photoUploadUrls(id, _obj(req));
      case ('POST', ['exams', final id, 'answer-photos', 'read-urls']):
        _need(u, ['grade_exams', 'view_results']);
        return _photoReadUrls(id, _obj(req));
      case ('POST', ['question-bank', 'image-upload-urls']):
        _need(u, ['create_exams']);
        return _bankUploadUrls(_obj(req));
      case ('POST', ['question-bank', 'image-read-urls']):
        _need(u, ['create_exams']);
        final ids = _obj(req)['imageIds'];
        if (ids is! List || ids.isEmpty || ids.length > 300) {
          throw FakeHttpError(400, 'validation_failed', 'imageIds');
        }
        return _json({
          'items': [
            for (final i in ids)
              {'imageId': i, ..._sign('t/$tenantId/bank/$i', 'GET', 300)},
          ],
        });

      case ('GET', ['reports', 'money']):
        _need(u, ['view_reports']);
        return _moneyReport(req.url.queryParameters['month']);

      case ('GET', ['billing', 'subscription']):
        _auth(req);
        return _json(billing);
      case ('GET', ['billing', 'plans']):
        return _json({
          'plans': [
            for (final (c, n, m, y, ms, ma) in const [
              ('basic', 'أساسي', '199.00', '1990.00', 120, 1),
              ('pro', 'محترف', '399.00', '3990.00', 400, 5),
              ('center', 'خبير', '699.00', '6990.00', null, 15),
            ])
              {
                'code': c,
                'nameAr': n,
                'tagline': '',
                'recommended': c == 'pro',
                'priceMonthEgp': m,
                'priceYearEgp': y,
                'maxStudents': ms,
                'maxAssistants': ma,
              },
          ],
          'trial': {'days': 30, 'planName': 'محترف'},
          'pricesPublic': false,
        });
      case ('GET', ['billing', 'payments']):
        _ownerOnly(_auth(req));
        return _json({'payments': <Object?>[]});
      case ('GET', ['billing', 'onboarding']):
        _auth(req);
        return _json({
          'items': [
            for (final k in const [
              'group_created',
              'students_added',
              'attendance_taken',
              'invoices_issued',
              'family_code_shared',
            ])
              {'key': k, 'reachedAt': null},
          ],
        });
      case ('GET', ['billing', 'referral']):
        _ownerOnly(_auth(req));
        return _json({
          'code': 'fake01',
          'link': 'https://mudarris.online/join?ref=fake01',
          'familyInviteLink': null,
          'rewards': <Object?>[],
          'monthsGrantedThisYear': 0,
          'capRemaining': 12,
        });
      case ('POST', ['billing', 'checkout']):
        _ownerOnly(_auth(req));
        final b = _obj(req);
        if (b['planCode'] is! String ||
            (b['interval'] != 'month' && b['interval'] != 'year')) {
          throw FakeHttpError(400, 'validation_failed', 'planCode/interval');
        }
        return _json({
          'checkoutUrl': 'https://pay.fake.test/checkout/1',
          'paymentId': '0193a1b2-0000-7000-8000-00000000b001',
        }, 201);
      case ('POST', ['billing', 'auto-renew']):
        _ownerOnly(_auth(req));
        billing = {...billing, 'autoRenew': _obj(req)['enabled'] == true};
        return _json(billing, 201);
      case ('POST', ['billing', 'cancel']):
        _ownerOnly(_auth(req));
        billing = {...billing, 'cancelAtPeriodEnd': true};
        return _json(billing, 201);
      case ('POST', ['billing', 'resume']):
        _ownerOnly(_auth(req));
        billing = {...billing, 'cancelAtPeriodEnd': false};
        return _json(billing, 201);

      case ('GET', ['profile']):
        final profile = sync.row('teacher_profiles', tenantId)!..remove('id');
        final links = sync.rows('teacher_links')
          ..sort(
            (a, b) => (a['sortOrder'] as int).compareTo(b['sortOrder'] as int),
          );
        return _json({...profile, 'slug': _slug, 'links': links});
      case ('PUT', ['profile', 'slug']):
        _need(u, ['manage_settings']);
        final slug = _obj(req)['slug'];
        const reserved = {'api', 'admin', 'www', 'app', 'login', 'signup', 'k'};
        if (slug is! String ||
            !RegExp(r'^[a-z0-9][a-z0-9-]{1,30}[a-z0-9]$').hasMatch(slug) ||
            reserved.contains(slug)) {
          throw FakeHttpError(400, 'validation_failed', 'Bad slug');
        }
        if (takenSlugs.contains(slug)) {
          throw FakeHttpError(409, 'slug_taken', 'Slug taken');
        }
        _slug = slug;
        return _json({'slug': slug});
      case ('POST', ['profile', 'media', final kind && ('logo' || 'cover')]):
        _need(u, ['manage_settings']);
        final type = req.headers['content-type'];
        if (!const {'image/png', 'image/jpeg', 'image/webp'}.contains(type)) {
          throw FakeHttpError(415, 'unsupported_media', 'Only pictures');
        }
        final version = sha256
            .convert(req.bodyBytes)
            .toString()
            .substring(0, 16);
        media[kind] = (bytes: req.bodyBytes, type: type!, version: version);
        sync.patchProfile({'${kind}Version': version});
        return _json({'kind': kind, 'version': version});
      case ('DELETE', ['profile', 'media', final kind && ('logo' || 'cover')]):
        _need(u, ['manage_settings']);
        if (media.remove(kind) == null) {
          throw FakeHttpError(404, 'not_found', 'No $kind is set');
        }
        sync.patchProfile({'${kind}Version': null});
        return _empty();

      case ('PUT', ['devices', 'push-token']):
        final b = _obj(req);
        if (b['token'] is! String ||
            (b['platform'] != 'android' && b['platform'] != 'ios')) {
          throw FakeHttpError(
            400,
            'validation_failed',
            'token and platform are required',
          );
        }
        _pushTokens.putIfAbsent(u.id, () => {}).add(b['token'] as String);
        return _empty();
      case ('DELETE', ['devices', 'push-token']):
        _pushTokens[u.id]?.remove(_obj(req)['token']);
        return _empty();
    }
    throw FakeHttpError(404, 'not_found', 'No route $m /$route');
  }

  // ------------------------------------------------------------------ auth

  ({String access, String refresh}) _issue(String userId, String family) {
    _tokenCounter++;
    final access = 'acc-$_tokenCounter-${_random.nextInt(1 << 30)}';
    final refresh = 'ref-$_tokenCounter-${_random.nextInt(1 << 30)}';
    _access[access] = userId;
    _refresh[refresh] = _Refresh(userId, family);
    return (access: access, refresh: refresh);
  }

  http.Response _login(Map<String, dynamic> b) {
    final u = _users.values
        .where(
          (x) =>
              x.email == b['email'] &&
              x.password == b['password'] &&
              x.status == 'active',
        )
        .firstOrNull;
    if (u == null) {
      throw FakeHttpError(
        401,
        'invalid_credentials',
        'Invalid email or password',
      );
    }
    final t = _issue(u.id, newId());
    return _json({
      'accessToken': t.access,
      'refreshToken': t.refresh,
      'user': {'id': u.id, 'email': u.email, 'displayName': u.displayName},
      'tenant': {'id': tenantId, 'displayName': tenantName},
      'mustChangePassword': u.mustChangePassword,
    });
  }

  void _revokeFamily(String family) {
    for (final r in _refresh.values) {
      if (r.family == family) r.revoked = true;
    }
  }

  /// auth.service.ts `refresh`: unknown is `invalid_token`; rotated or revoked is
  /// `token_reused` and revokes the whole family; otherwise rotate (single use).
  http.Response _refreshRoute(Map<String, dynamic> b) {
    final row = _refresh[b['refreshToken']];
    if (row == null) {
      throw FakeHttpError(401, 'invalid_token', 'Invalid refresh token');
    }
    if (row.rotated || row.revoked) {
      _revokeFamily(row.family);
      throw FakeHttpError(
        401,
        'token_reused',
        'Refresh token was already used',
      );
    }
    if (_users[row.userId]?.status != 'active') {
      throw FakeHttpError(401, 'invalid_token', 'Invalid refresh token');
    }
    row.rotated = true;
    final t = _issue(row.userId, row.family);
    refreshCount++;
    return _json({'accessToken': t.access, 'refreshToken': t.refresh});
  }

  http.Response _logout(Map<String, dynamic> b) {
    final row = _refresh[b['refreshToken']];
    if (row != null) {
      _revokeFamily(row.family);
      final push = b['pushToken'];
      if (push is String) _pushTokens[row.userId]?.remove(push);
    }
    return _empty();
  }

  http.Response _changePassword(FakeStaffUser u, Map<String, dynamic> b) {
    final next = b['newPassword'];
    if (next is! String ||
        next.length < kMinPasswordLength ||
        next.length > kMaxPasswordLength ||
        b['currentPassword'] is! String) {
      throw FakeHttpError(400, 'validation_failed', 'Bad password');
    }
    final keep = _refresh[b['refreshToken']];
    if (keep == null || keep.userId != u.id || keep.rotated || keep.revoked) {
      throw FakeHttpError(401, 'invalid_token', 'Invalid refresh token');
    }
    if (b['currentPassword'] != u.password) {
      throw FakeHttpError(
        400,
        'wrong_password',
        'Current password is incorrect',
      );
    }
    u.password = next;
    u.mustChangePassword = false;
    for (final r in _refresh.values) {
      if (r.userId == u.id && r.family != keep.family) r.revoked = true;
    }
    _pushTokens.remove(u.id);
    return _empty();
  }

  // ------------------------------------------------------------------ staff, codes, alerts

  Map<String, String> _codes(String studentId) {
    final id = studentId.toLowerCase();
    if (sync.row('students', id) == null) {
      throw FakeHttpError(404, 'not_found', 'Unknown student');
    }
    return sync.accessCodes.putIfAbsent(
      id,
      () => {
        'parent': FakeSyncServer.newAccessCodeRaw(),
        'student': FakeSyncServer.newAccessCodeRaw(),
      },
    );
  }

  static final _emailRe = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

  /// staff.service.ts `assertWithinCaller`: a non-owner may only grant or touch access that
  /// is a subset of their own permissions.
  static void _assertWithinCaller(FakeStaffUser actor, List<String> perms) {
    if (actor.role == 'owner') return;
    if (!perms.every(actor.perms.contains)) {
      throw FakeHttpError(
        403,
        'forbidden',
        'You cannot grant or change access beyond your own',
      );
    }
  }

  /// staff.controller.ts `permissions`: an array (max 100) of known permission names.
  static List<String>? _permsArg(Object? v) {
    if (v == null) return null;
    if (v is! List ||
        v.length > 100 ||
        v.any((p) => p is! String || !kFakeAllPermissions.contains(p))) {
      throw FakeHttpError(400, 'validation_failed', 'Unknown permission');
    }
    return v.cast<String>().toList();
  }

  static String? _roleArg(Object? v) {
    if (v == null) return null;
    if (v is! String || !kFakeRolePresets.containsKey(v)) {
      throw FakeHttpError(
        400,
        'validation_failed',
        'role must be one of ${kFakeRolePresets.keys}',
      );
    }
    return v;
  }

  /// `POST /staff` (staff.service.ts `create`): permissions default to the role's preset.
  http.Response _createStaff(FakeStaffUser actor, Map<String, dynamic> b) {
    final rawEmail = b['email'];
    final email = rawEmail is String ? rawEmail.trim().toLowerCase() : null;
    final name = b['displayName'] is String
        ? (b['displayName'] as String).trim()
        : null;
    if (email == null ||
        !_emailRe.hasMatch(email) ||
        name == null ||
        name.isEmpty ||
        name.length > 200 ||
        b['role'] == null) {
      throw FakeHttpError(400, 'validation_failed', 'email, displayName, role');
    }
    final role = _roleArg(b['role'])!;
    final perms = _permsArg(b['permissions']) ?? kFakeRolePresets[role]!;
    _assertWithinCaller(actor, perms);
    if (_users.values.any((x) => x.email == email)) {
      throw FakeHttpError(409, 'email_taken', 'Email is already registered');
    }
    final password = 'init-${_random.nextInt(1 << 30)}';
    final id = addStaff(
      email: email,
      password: password,
      displayName: name,
      role: role,
      perms: perms,
      mustChangePassword: true,
    );
    return _json({'id': id, 'email': email, 'initialPassword': password}, 201);
  }

  /// The member [me] may change (staff.service.ts `editable`): never the owner, never himself, never somebody who may do
  /// more than he may.
  FakeStaffUser _editable(FakeStaffUser me, String id) {
    final target = _users[id.toLowerCase()];
    if (target == null) {
      throw FakeHttpError(404, 'not_found', 'Staff member not found');
    }
    if (target.role == 'owner') {
      throw FakeHttpError(403, 'forbidden', 'The owner cannot be edited');
    }
    if (target.id == me.id) {
      throw FakeHttpError(403, 'forbidden', 'You cannot edit your own access');
    }
    _assertWithinCaller(me, target.perms);
    return target;
  }

  void _signOut(FakeStaffUser x) {
    for (final r in _refresh.values) {
      if (r.userId == x.id) r.revoked = true;
    }
    _pushTokens.remove(x.id);
  }

  /// `POST /staff/:id/password` (staff.service.ts `newPassword`).
  http.Response _newStaffPassword(FakeStaffUser me, String id) {
    final target = _editable(me, id)
      ..password = 'init-${_random.nextInt(1 << 30)}'
      ..mustChangePassword = true;
    _signOut(target);
    return _json({
      'id': target.id,
      'email': target.email,
      'initialPassword': target.password,
    });
  }

  /// `PATCH /staff/:id` (staff.service.ts `update`): the owner and yourself are `403`; the
  /// caller must already cover the member's current permissions and the new ones; a real
  /// role change without `permissions` resets them to the new role's preset.
  http.Response _updateStaff(
    FakeStaffUser me,
    String id,
    Map<String, dynamic> b,
  ) {
    final role = _roleArg(b['role']);
    final perms = _permsArg(b['permissions']);
    final status = b['status'];
    if (status != null && status != 'active' && status != 'disabled') {
      throw FakeHttpError(400, 'validation_failed', 'status');
    }
    if (role == null && perms == null && status == null) {
      throw FakeHttpError(400, 'validation_failed', 'nothing to update');
    }
    final target = _editable(me, id);
    final nextRole = role ?? target.role;
    final roleChanged = role != null && role != target.role;
    final nextPerms =
        perms ?? (roleChanged ? kFakeRolePresets[nextRole]! : target.perms);
    _assertWithinCaller(me, nextPerms);
    target
      ..role = nextRole
      ..perms = List.of(nextPerms);
    if (status is String) {
      target.status = status;
      if (status != 'active') _signOut(target);
    }
    return _json(target.toJson());
  }

  http.Response _listActivity(FakeStaffUser u, Map<String, String> q) {
    final limit = int.tryParse(q['limit'] ?? '30') ?? 30;
    final money = u.role == 'owner' || u.perms.contains('view_payments');
    var list = [
      for (final e in _activity.reversed)
        if ((q['actor'] == null || (e['actor'] as Map?)?['id'] == q['actor']) &&
            (q['topic'] == null || e['topic'] == q['topic']) &&
            (money || e['topic'] != 'money'))
          e,
    ];
    final before = q['before'];
    if (before != null) {
      final i = list.indexWhere((e) => e['id'] == before);
      list = i < 0 ? [] : list.sublist(i + 1);
    }
    final page = list.take(limit).toList();
    return _json({
      'items': page,
      'next': list.length > limit ? page.last['id'] : null,
    });
  }

  http.Response _listAlerts(Map<String, String> q) {
    final limit = int.tryParse(q['limit'] ?? '30') ?? 30;
    var list = _alerts.reversed.toList();
    final before = q['before'];
    if (before != null) {
      final i = list.indexWhere((a) => a.id == before);
      list = i < 0 ? [] : list.sublist(i + 1);
    }
    final page = list.take(limit).toList();
    return _json({
      'items': [
        for (final a in page)
          {
            'id': a.id,
            'kind': a.kind,
            'title': a.title,
            'body': a.body,
            'data': a.data,
            'createdAt': a.createdAt,
            'seen': a.seen,
          },
      ],
      'unseen': _alerts.where((a) => !a.seen).length,
      'next': list.length > limit ? page.last.id : null,
    });
  }

  // ------------------------------------------------------------------ exams & files

  Map<String, Object?> _newSecret(int version) {
    final bytes = List<int>.generate(32, (_) => _random.nextInt(256));
    return {
      'version': version,
      'secret': base64Url.encode(bytes).replaceAll('=', ''),
      'validUntil': null,
    };
  }

  http.Response _lanSecretAnswer({required bool withSecrets}) {
    final cur = _lanSecrets.last;
    final prev = _lanSecrets.length > 1
        ? _lanSecrets[_lanSecrets.length - 2]
        : null;
    final prevLive =
        prev != null &&
        _clock().isBefore(DateTime.parse(prev['validUntil'] as String));
    return _json(
      {
        'current': {
          'version': cur['version'],
          if (withSecrets) 'secret': cur['secret'],
        },
        'previous': prevLive
            ? {
                'version': prev['version'],
                if (withSecrets) 'secret': prev['secret'],
                'validUntil': prev['validUntil'],
              }
            : null,
      },
      200,
      {'cache-control': 'no-store'},
    );
  }

  Map<String, Object?> _sign(
    String key,
    String method,
    int ttlSeconds, {
    String? contentType,
    int? bytes,
  }) {
    final token = sha256
        .convert(
          utf8.encode(
            '$key|$method|${_tokenCounter++}|${_random.nextInt(1 << 30)}',
          ),
        )
        .toString()
        .substring(0, 32);
    final exp = _clock().add(Duration(seconds: ttlSeconds));
    _signed[token] = _SignedObject(
      key,
      method,
      exp,
      contentType: contentType,
      bytes: bytes,
    );
    return {
      'url': Uri(
        scheme: 'https',
        host: signedHost,
        path: '/o/$token',
      ).toString(),
      'expiresAt': _iso(exp),
    };
  }

  http.Response _fileUrl(String examId, String set) {
    final key = _examFiles[examId.toLowerCase()]?[set];
    final exam = sync.row('exams', examId);
    if (key == null || (exam != null && exam['status'] == 'deleted')) {
      throw FakeHttpError(404, 'not_found', 'No $set file');
    }
    final hash = RegExp(r'-([0-9a-f]{64})\.json$').firstMatch(key)!.group(1);
    return _json({
      ..._sign(key, 'GET', 300),
      'hash': hash,
      'bytes': _objects[key]!.length,
    });
  }

  http.Response _imageUrls(String examId, String? set, Map<String, dynamic> b) {
    if (set != 'questions' && set != 'essays') {
      throw FakeHttpError(400, 'validation_failed', 'set');
    }
    final ids = b['imageIds'];
    if (ids is! List || ids.isEmpty || ids.length > 300) {
      throw FakeHttpError(400, 'validation_failed', 'imageIds');
    }
    if (_examFiles[examId.toLowerCase()]?[set] == null) {
      throw FakeHttpError(404, 'not_found', 'No $set file');
    }
    final known = _examImages['${examId.toLowerCase()}|$set'] ?? const {};
    return _json({
      'items': [
        for (final i in ids)
          if (known.containsKey(i))
            {'imageId': i, ..._sign(known[i]!, 'GET', 300)},
      ],
      'unknown': [
        for (final i in ids)
          if (!known.containsKey(i)) i,
      ],
    });
  }

  static const _imageTypes = {'image/jpeg', 'image/png', 'image/webp'};

  Map<String, Object?> _putUrl(String key, String contentType, int bytes) {
    final s = _sign(key, 'PUT', 600, contentType: contentType, bytes: bytes);
    return {
      ...s,
      'headers': {'Content-Type': contentType, 'Content-Length': '$bytes'},
    };
  }

  http.Response _photoUploadUrls(String examId, Map<String, dynamic> b) {
    final photos = b['photos'];
    if (photos is! List || photos.isEmpty || photos.length > 50) {
      throw FakeHttpError(400, 'validation_failed', 'photos');
    }
    if (sync.row('exams', examId) == null) {
      throw FakeHttpError(404, 'not_found', 'exam');
    }
    final items = <Map<String, Object?>>[];
    for (final raw in photos) {
      final ph = (raw as Map).cast<String, dynamic>();
      final type = ph['contentType'];
      final bytes = ph['bytes'];
      if (!_imageTypes.contains(type) ||
          bytes is! int ||
          bytes < 1 ||
          bytes > 5242880) {
        throw FakeHttpError(400, 'validation_failed', 'contentType/bytes');
      }
      final student = ph['studentId'] as String;
      if (sync.row('students', student) == null) {
        throw FakeHttpError(404, 'not_found', 'student');
      }
      final key =
          't/$tenantId/exams/${examId.toLowerCase()}/answers/${student.toLowerCase()}/${ph['photoId']}';
      items.add({
        'studentId': student,
        'photoId': ph['photoId'],
        ..._putUrl(key, type as String, bytes),
      });
    }
    return _json({'items': items});
  }

  /// URLs for photos that were uploaded (the API checks the result's `photoIds`).
  http.Response _photoReadUrls(String examId, Map<String, dynamic> b) {
    final list = b['items'];
    if (list is! List || list.isEmpty || list.length > 200) {
      throw FakeHttpError(400, 'validation_failed', 'items');
    }
    final items = <Map<String, Object?>>[];
    final unknown = <Map<String, Object?>>[];
    for (final raw in list) {
      final it = (raw as Map).cast<String, dynamic>();
      final key =
          't/$tenantId/exams/${examId.toLowerCase()}/answers/${(it['studentId'] as String).toLowerCase()}/${it['photoId']}';
      final ref = {'studentId': it['studentId'], 'photoId': it['photoId']};
      if (uploads.containsKey(key)) {
        items.add({...ref, ..._sign(key, 'GET', 300)});
      } else {
        unknown.add(ref);
      }
    }
    return _json({'items': items, 'unknown': unknown});
  }

  http.Response _bankUploadUrls(Map<String, dynamic> b) {
    final list = b['items'];
    if (list is! List || list.isEmpty || list.length > 50) {
      throw FakeHttpError(400, 'validation_failed', 'items');
    }
    return _json({
      'items': [
        for (final raw in list)
          () {
            final it = (raw as Map).cast<String, dynamic>();
            final type = it['contentType'];
            final bytes = it['bytes'];
            if (!_imageTypes.contains(type) ||
                bytes is! int ||
                bytes < 1 ||
                bytes > 2097152) {
              throw FakeHttpError(
                400,
                'validation_failed',
                'contentType/bytes',
              );
            }
            return {
              'imageId': it['imageId'],
              ..._putUrl(
                't/$tenantId/bank/${it['imageId']}',
                type as String,
                bytes,
              ),
            };
          }(),
      ],
    });
  }

  /// Signed URLs need no `Authorization`; they expire (`403`) and a PUT must send exactly
  /// the signed `Content-Type` and a body of exactly the signed length.
  http.Response _signedRequest(http.Request req) {
    final segs = req.url.pathSegments;
    final s = segs.length == 2 && segs[0] == 'o' ? _signed[segs[1]] : null;
    if (s == null) return http.Response('not found', 404);
    if (s.method != req.method || _clock().isAfter(s.expiresAt)) {
      return http.Response('forbidden', 403);
    }
    if (s.method == 'GET') {
      final bytes = _objects[s.key] ?? uploads[s.key];
      if (bytes == null) return http.Response('not found', 404);
      return http.Response.bytes(
        bytes,
        200,
        headers: {
          'content-type': s.key.endsWith('.json')
              ? 'application/json'
              : 'application/octet-stream',
        },
      );
    }
    final type = req.headers['content-type'] ?? req.headers['Content-Type'];
    if (type != s.contentType || req.bodyBytes.length != s.bytes) {
      return http.Response('signature mismatch', 403);
    }
    uploads[s.key] = Uint8List.fromList(req.bodyBytes);
    return http.Response('', 200);
  }

  // ------------------------------------------------------------------ reports

  /// docs "Month report": sums over the month's non-cancelled invoices; overdue iff
  /// pending/partial and tenant-local today > dueOn + graceDays.
  http.Response _moneyReport(String? month) {
    final m = month == null
        ? null
        : RegExp(r'^(\d{4})-(0[1-9]|1[0-2])$').firstMatch(month);
    final year = m == null ? 0 : int.parse(m.group(1)!);
    if (m == null || year < 1900 || year > 2999) {
      throw FakeHttpError(400, 'validation_failed', 'month must be YYYY-MM');
    }
    final grace =
        ((sync.row('teacher_profiles', tenantId)!['billing']
                as Map)['graceDays']
            as int?) ??
        0;
    final today = fakeCairoToday(_clock());
    var expected = 0, collected = 0, outstanding = 0, overdueOut = 0;
    final counts = {
      'invoices': 0,
      'paid': 0,
      'partial': 0,
      'pending': 0,
      'overdue': 0,
      'cancelled': 0,
    };
    for (final i in sync.rows('invoices').where((i) => i['month'] == month)) {
      if (i['status'] == 'cancelled') {
        counts['cancelled'] = counts['cancelled']! + 1;
        continue;
      }
      final net = Money.parse(i['net'] as String).piastres;
      final col = Money.parse(i['collected'] as String).piastres;
      final out = max(0, net - col);
      expected += net;
      collected += min(col, net);
      outstanding += out;
      counts['invoices'] = counts['invoices']! + 1;
      final status = i['status'] as String;
      final overdue =
          (status == 'pending' || status == 'partial') &&
          today.isAfter(
            DateTime.parse(
              '${i['dueOn']}T00:00:00Z',
            ).add(Duration(days: grace)),
          );
      if (overdue) {
        overdueOut += out;
        counts['overdue'] = counts['overdue']! + 1;
      } else {
        counts[status] = counts[status]! + 1;
      }
    }
    var credit = 0;
    for (final c in sync.rows('student_credits')) {
      credit += max(0, Money.parse(c['balance'] as String).piastres);
    }
    return _json({
      'month': month,
      'expected': Money(expected).toWire(),
      'collected': Money(collected).toWire(),
      'outstanding': Money(outstanding).toWire(),
      'overdueOutstanding': Money(overdueOut).toWire(),
      'creditTotal': Money(credit).toWire(),
      'counts': counts,
    });
  }
}
