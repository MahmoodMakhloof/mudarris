import 'dart:async';
import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../app/env.dart';
import '../data/app_lifecycle_refresher.dart';
import '../data/family_read_repository.dart';
import '../data/keyring_store.dart';
import '../data/push_registrar.dart';
import '../features/notifications/notification_links.dart';
import '../features/notifications/notifications_cubit.dart'
    show notificationsPageSize, notificationsPath;
import 'exam_open.dart';

/// Firebase client options from `--dart-define` (not secret).
class FirebaseConfig {
  const FirebaseConfig({
    required this.apiKey,
    required this.appId,
    required this.projectId,
    required this.senderId,
  });

  /// Null when any define is missing: push is then off.
  static FirebaseConfig? fromEnv() => Env.pushConfigured
      ? const FirebaseConfig(
          apiKey: Env.fcmApiKey,
          appId: Env.fcmAppId,
          projectId: Env.fcmProjectId,
          senderId: Env.fcmSenderId,
        )
      : null;

  FirebaseOptions get options => FirebaseOptions(
    apiKey: apiKey,
    appId: appId,
    messagingSenderId: senderId,
    projectId: projectId,
  );

  final String apiKey;
  final String appId;
  final String projectId;
  final String senderId;
}

class PushChannel {
  const PushChannel(this.id, this.name, this.description);
  final String id;
  final String name;
  final String description;
}

/// The server's `android.notification.channel_id` values a family device gets
/// (`money`, `school`; `staff` is teacher-only).
const pushChannels = [
  PushChannel('money', 'المدفوعات', 'المدفوعات المسجّلة'),
  PushChannel(
    'school',
    'المدرسة',
    'الحضور والواجبات والامتحانات والملخص اليومي',
  ),
];

/// Everything Firebase, behind one seam so tests never touch a platform channel.
abstract class FirebaseFacade {
  Future<void> initialize(FirebaseConfig c);
  Future<void> setBackgroundHandler();
  Future<bool> requestPermission();
  Future<String?> getToken();
  Stream<String> get onTokenRefresh;
  Stream<RemoteMessage> get onMessage;
  Stream<RemoteMessage> get onMessageOpenedApp;
  Future<RemoteMessage?> getInitialMessage();
}

/// Local notifications behind a seam. [payload] is the push `data` as JSON.
abstract class LocalNotifier {
  Future<void> init(void Function(String? payload) onTap);
  Future<void> createChannels(List<PushChannel> channels);
  Future<void> show({
    required int id,
    required String title,
    String? body,
    required String channelId,
    required String payload,
  });
  Future<String?> launchPayload();
}

/// Background / terminated FCM handler. Deliberately minimal: the system shows
/// the `notification` payload itself, so this isolate only makes sure Firebase
/// is initialised. It never opens the database or the keyring: key creation
/// (the secure-storage key for the encrypted DB) and the repository's
/// in-flight coalescing are per isolate (Task 5 ledger), so a second isolate
/// must not create or refresh anything. Dedupe is therefore foreground only:
/// the server's `tag`/`collapse_key` = `notificationId` collapses banners.
@pragma('vm:entry-point')
Future<void> familyPushBackgroundHandler(RemoteMessage message) async {
  // `--dart-define`s are compile-time constants, so a fresh isolate sees them.
  final c = FirebaseConfig.fromEnv();
  if (c == null || Firebase.apps.isNotEmpty) return;
  await Firebase.initializeApp(options: c.options);
}

const _maxSeen = 500;

/// Optional FCM: registers the token on every key and routes each push to the
/// key it was meant for. With no [config] nothing here runs.
class FamilyPush implements PushRegistrar {
  FamilyPush({
    required FirebaseFacade firebase,
    required LocalNotifier local,
    required KeyringStore keyring,
    required FamilyApi api,
    required FamilyReadRepository reads,
    required VisibleRoutes visible,
    required Database db,
    FirebaseConfig? config,
    bool Function()? isForeground,
    this.onLink,
  }) : _fb = firebase,
       _local = local,
       _keyring = keyring,
       _api = api,
       _reads = reads,
       _visible = visible,
       _db = db,
       _config = config,
       _isForeground = isForeground ?? (() => true);

  final FirebaseFacade _fb;
  final LocalNotifier _local;
  final KeyringStore _keyring;
  final FamilyApi _api;
  final FamilyReadRepository _reads;
  final VisibleRoutes _visible;
  final Database _db;
  final FirebaseConfig? _config;
  final bool Function() _isForeground;

  /// Where a tap goes (the router). Set after the router exists.
  void Function(NotificationLink link)? onLink;

  final _subs = <StreamSubscription<Object?>>[];
  Future<void> _chain = Future.value();
  String? _fcmToken;

  /// False and a no-op unless push was configured at build time.
  Future<bool> init() async {
    final cfg = _config;
    if (cfg == null) return false;
    try {
      await _fb.initialize(cfg);
      await _fb.setBackgroundHandler();
      await _local.init(_onLocalTap);
      await _local.createChannels(pushChannels);
      await _fb.requestPermission();
      _fcmToken = await _fb.getToken();
    } catch (_) {
      return false;
    }
    _subs
      ..add(
        _fb.onTokenRefresh.listen((t) {
          _fcmToken = t;
          unawaited(registerAll().catchError((Object _) {}));
        }),
      )
      ..add(
        _fb.onMessage.listen(
          (m) => unawaited(onMessage(m).catchError((Object _) {})),
        ),
      )
      ..add(
        _fb.onMessageOpenedApp.listen(
          (m) => unawaited(_tap(_dataOf(m)).catchError((Object _) {})),
        ),
      );
    try {
      final initial = await _fb.getInitialMessage();
      if (initial != null) {
        await _tap(_dataOf(initial));
      } else {
        _onLocalTap(await _local.launchPayload());
      }
    } catch (_) {}
    await registerAll();
    return true;
  }

  /// The current token on every key (init and token refresh).
  Future<void> registerAll() async {
    for (final e in await _keyring.entries()) {
      await register(e);
    }
  }

  /// `PUT /family/push-token` for one key. A 401 drops that key's local state
  /// with no network call (P4-3); any other failure retries on the next
  /// init or token refresh.
  @override
  Future<void> register(KeyEntry entry) async {
    final fcm = _fcmToken;
    if (fcm == null || fcm.isEmpty) return;
    final token = await _keyring.token(entry.entryId);
    if (token == null) return;
    try {
      await _api.pushToken(token, fcm);
      await _keyring.setPushRegistered(entry.entryId);
    } on ApiException catch (e) {
      if (e.status == 401) {
        await _reads.dropIfUnauthorized(entry.entryId, token);
      }
    } on NetworkException {
      // Retried on the next init or token refresh.
    }
  }

  /// A foreground message. Serialised so a duplicate delivered twice at once
  /// is still shown once.
  Future<void> onMessage(RemoteMessage m) {
    final run = _chain.then((_) => _handle(m));
    _chain = run.then<void>((_) {}, onError: (_) {});
    return run;
  }

  Future<void> _handle(RemoteMessage m) async {
    final data = _dataOf(m);
    final id = data['notificationId'];
    if (id == null || id.isEmpty) return;
    if (!await _firstSight(id)) return;
    final keys = await _match(data);
    if (keys.isEmpty) return;
    final title = m.notification?.title ?? data['title'] ?? '';
    if (title.isNotEmpty && _isForeground() && !ExamOpen.isOpen) {
      await _local.show(
        id: id.hashCode & 0x7fffffff,
        title: title,
        body: m.notification?.body ?? data['body'],
        channelId: FamilyNotificationKind.isMoneyWire(data['kind'])
            ? 'money'
            : 'school',
        payload: jsonEncode(data),
      );
    }
    await _refresh(keys);
  }

  /// Records [id]; false when it was already there (dedupe). Keeps the newest
  /// 500 rows.
  Future<bool> _firstSight(String id) async {
    final seen = await _db.query(
      'seen_push',
      where: 'notification_id = ?',
      whereArgs: [id],
    );
    if (seen.isNotEmpty) return false;
    await _db.insert('seen_push', {
      'notification_id': id,
      'at': DateTime.now().millisecondsSinceEpoch,
    });
    await _db.rawDelete(
      'DELETE FROM seen_push WHERE rowid NOT IN '
      '(SELECT rowid FROM seen_push ORDER BY at DESC, rowid DESC LIMIT $_maxSeen)',
    );
    return true;
  }

  /// The keys a push is for: `(tenantId, studentId)` and the audience's scope.
  /// A missing or unknown audience matches nothing (fail closed). Parent key
  /// first.
  Future<List<KeyEntry>> _match(Map<String, String> data) async {
    final tenant = data['tenantId'];
    final student = data['studentId'];
    if (tenant == null || tenant.isEmpty) return const [];
    if (student == null || student.isEmpty) return const [];
    var scopes = switch (data['audience']) {
      'parent' => {FamilyScope.parent},
      'student' => {FamilyScope.student},
      'both' => {FamilyScope.parent, FamilyScope.student},
      _ => const <FamilyScope>{},
    };
    // Money is for a parent key only, whatever the audience says.
    if (FamilyNotificationKind.isMoneyWire(data['kind'])) {
      scopes = scopes.intersection({FamilyScope.parent});
    }
    final keys = [
      for (final e in await _keyring.entries())
        if (e.tenantId == tenant &&
            e.studentId == student &&
            scopes.contains(e.scope))
          e,
    ];
    keys.sort(
      (a, b) =>
          a.scope == b.scope ? 0 : (a.scope == FamilyScope.parent ? -1 : 1),
    );
    return keys;
  }

  /// Forced (a push means new data; the 10 s rule would hide it): the inbox
  /// page that feeds the unseen badge, plus the routes on screen.
  Future<void> _refresh(List<KeyEntry> keys) async {
    final gid = _visible.groupId;
    final routes = _visible.routes;
    Future<void> go(String entryId, String path, Map<String, String>? q) =>
        _reads
            .refresh(entryId, path, query: q, force: true)
            .catchError((Object _) {});
    await Future.wait([
      for (final e in keys) ...[
        go(e.entryId, notificationsPath, {'limit': '$notificationsPageSize'}),
        if (gid != null && e.groupId == gid)
          for (final r in routes.entries)
            if (r.key != notificationsPath) go(e.entryId, r.key, r.value),
      ],
    ]);
  }

  void _onLocalTap(String? payload) {
    if (payload == null || payload.isEmpty) return;
    try {
      final j = jsonDecode(payload);
      if (j is! Map) return;
      unawaited(
        _tap({
          for (final e in j.entries)
            if (e.value != null) '${e.key}': '${e.value}',
        }).catchError((Object _) {}),
      );
    } catch (_) {}
  }

  /// A tap: the same deep link as the inbox (Task 14, P4-10); no matching key
  /// means nowhere to go.
  Future<void> _tap(Map<String, String> data) async {
    final keys = await _match(data);
    if (keys.isEmpty) return;
    final n = FamilyNotification.fromJson({
      'id': data['notificationId'] ?? '',
      'kind': data['kind'] ?? '',
      'title': '',
      'body': '',
      'data': data,
      'createdAt': '',
    });
    onLink?.call(notificationLink(n, keys.first));
  }

  static Map<String, String> _dataOf(RemoteMessage m) => {
    for (final e in m.data.entries)
      if (e.value != null) e.key: e.value.toString(),
  };

  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
  }
}
