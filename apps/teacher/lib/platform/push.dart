import 'dart:async';
import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../app/env.dart';
import '../data/db/tables.dart';
import '../features/registrations/registrations_routes.dart';

// Optional staff push (docs/NOTIFICATIONS.md). Everything here is a no-op until
// the four FCM_* dart-defines are supplied at build time: no google-services.json,
// nothing secret committed, and Firebase is never touched (so a debug or
// self-built APK without defines runs exactly as before).

/// The Dart-only Firebase client options (not secret; from `--dart-define`).
class FirebaseOptionsValues {
  const FirebaseOptionsValues({
    required this.apiKey,
    required this.appId,
    required this.projectId,
    required this.messagingSenderId,
  });

  /// From the `FCM_*` defines.
  factory FirebaseOptionsValues.fromEnv() => const FirebaseOptionsValues(
    apiKey: Env.fcmApiKey,
    appId: Env.fcmAppId,
    projectId: Env.fcmProjectId,
    messagingSenderId: Env.fcmSenderId,
  );

  final String apiKey;
  final String appId;
  final String projectId;
  final String messagingSenderId;
}

/// A push as the app sees it. `data.notificationId` dedupes (delivery is
/// at-least-once); `data.kind` routes a tap.
class PushMessage {
  const PushMessage({
    this.title,
    this.body,
    this.data = const {},
    this.channelId,
  });

  final String? title;
  final String? body;
  final Map<String, String> data;

  /// The channel the server named; `staff` when it named none.
  final String? channelId;

  String? get id => data['notificationId'];
  String? get kind => data['kind'];
}

/// An Android notification channel.
class PushChannel {
  const PushChannel(this.id, this.nameAr, this.descriptionAr);

  final String id;
  final String nameAr;
  final String descriptionAr;
}

/// The three channels the server names in `android.notification.channel_id`.
const kPushChannels = [
  PushChannel('money', 'المدفوعات', 'إشعارات المدفوعات والمستحقات'),
  PushChannel('school', 'المدرسة', 'إشعارات الحضور والواجبات والامتحانات'),
  PushChannel('staff', 'الفريق', 'تنبيهات للفريق مثل طلبات التسجيل'),
];

/// The slice of `firebase_core` / `firebase_messaging` this app uses; tests fake it.
abstract interface class FirebaseFacade {
  Future<void> initializeApp(FirebaseOptionsValues options);
  Future<void> requestPermission();
  Future<String?> getToken();
  Stream<String> get onTokenRefresh;

  /// A push that arrived while the app is in the foreground.
  Stream<PushMessage> get onMessage;

  /// The user tapped a push while the app was in the background.
  Stream<PushMessage> get onMessageOpenedApp;

  /// The push whose tap started the app from killed, if any.
  Future<PushMessage?> getInitialMessage();
}

/// Shows foreground pushes (the system shows background ones itself) and creates
/// the channels.
abstract interface class PushNotifier {
  Future<void> init();
  Future<void> createChannels(List<PushChannel> channels);
  Future<void> show(PushMessage message);

  /// The user tapped a notification this notifier showed.
  Stream<PushMessage> get onTap;
}

/// The last notification ids shown, newest last.
abstract interface class SeenIdStore {
  Future<List<String>> load();
  Future<void> save(List<String> ids);
}

/// [SeenIdStore] in `local_prefs` (key `push_seen_ids`, a JSON list).
class LocalPrefsSeenStore implements SeenIdStore {
  LocalPrefsSeenStore(this._db);

  final Database? Function() _db;

  static const key = 'push_seen_ids';

  @override
  Future<List<String>> load() async {
    final db = _db();
    if (db == null) return [];
    final rows = await db.query(
      LocalTables.localPrefs,
      where: 'key = ?',
      whereArgs: [key],
    );
    if (rows.isEmpty) return [];
    try {
      return [
        for (final x in jsonDecode(rows.first['value']! as String) as List)
          x as String,
      ];
    } on Object {
      return [];
    }
  }

  @override
  Future<void> save(List<String> ids) async {
    final db = _db();
    if (db == null) return;
    await db.insert(LocalTables.localPrefs, {
      'key': key,
      'value': jsonEncode(ids),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }
}

/// How many notification ids are remembered for the dedupe.
const kSeenIdsKept = 200;

/// The optional staff push.
class StaffPush {
  StaffPush({
    required this.firebase,
    required this.notifier,
    required this.seen,
    required this.registerToken,
    required this.openRoute,
    bool? configured,
    FirebaseOptionsValues? options,
  }) : _configured = configured ?? Env.pushConfigured,
       _options = options;

  final FirebaseFacade firebase;
  final PushNotifier notifier;
  final SeenIdStore seen;

  /// Stores the token and `PUT /devices/push-token`s it (best effort).
  final Future<void> Function(String token) registerToken;

  /// Opens an in-app route (the router enforces its permission).
  final void Function(String route) openRoute;

  final bool _configured;
  final FirebaseOptionsValues? _options;
  final _subs = <StreamSubscription<Object?>>[];
  Future<void> _queue = Future.value();
  bool _ready = false;

  /// False, touching nothing, unless every FCM define was supplied.
  Future<bool> init() async {
    if (!_configured) return false;
    if (_ready) return true;
    await firebase.initializeApp(_options ?? FirebaseOptionsValues.fromEnv());
    await notifier.init();
    await notifier.createChannels(kPushChannels);
    await firebase.requestPermission();
    _subs
      ..add(firebase.onMessage.listen(_foreground))
      ..add(firebase.onMessageOpenedApp.listen(_tap))
      ..add(notifier.onTap.listen(_tap))
      ..add(firebase.onTokenRefresh.listen(_register));
    _ready = true;
    final initial = await firebase.getInitialMessage();
    if (initial != null) _tap(initial);
    return true;
  }

  /// Registers this device's token; call after every login.
  Future<void> onLogin() async {
    if (!_ready) return;
    final token = await firebase.getToken();
    if (token != null && token.isNotEmpty) await _register(token);
  }

  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
  }

  Future<void> _register(String token) async {
    try {
      await registerToken(token);
    } on Object {
      // Best effort; retried on the next login or token refresh.
    }
  }

  void _foreground(PushMessage m) {
    // One at a time, so two copies of the same id cannot both pass the check.
    _queue = _queue.then((_) async {
      try {
        final id = m.id;
        List<String>? ids;
        if (id != null) {
          ids = await seen.load();
          if (ids.contains(id)) return;
        }
        await notifier.show(m);
        // Recorded only once the banner is up, so a failed show can be resent.
        if (id != null && ids != null) {
          ids.add(id);
          await seen.save(
            ids.length > kSeenIdsKept
                ? ids.sublist(ids.length - kSeenIdsKept)
                : ids,
          );
        }
      } on Object {
        // A failed banner must not stop the next one.
      }
    });
  }

  void _tap(PushMessage m) {
    if (m.kind == 'pending_registration') openRoute(kRegistrationsRoute);
  }
}

PushMessage _fromRemote(RemoteMessage m) => PushMessage(
  title: m.notification?.title,
  body: m.notification?.body,
  data: {for (final e in m.data.entries) e.key: '${e.value}'},
  channelId: m.notification?.android?.channelId,
);

/// [FirebaseFacade] over the real plugins.
class RealFirebaseFacade implements FirebaseFacade {
  @override
  Future<void> initializeApp(FirebaseOptionsValues o) async {
    if (Firebase.apps.isNotEmpty) return;
    await Firebase.initializeApp(
      options: FirebaseOptions(
        apiKey: o.apiKey,
        appId: o.appId,
        projectId: o.projectId,
        messagingSenderId: o.messagingSenderId,
      ),
    );
  }

  FirebaseMessaging get _fm => FirebaseMessaging.instance;

  @override
  Future<void> requestPermission() async {
    await _fm.requestPermission();
  }

  @override
  Future<String?> getToken() => _fm.getToken();

  @override
  Stream<String> get onTokenRefresh => _fm.onTokenRefresh;

  @override
  Stream<PushMessage> get onMessage =>
      FirebaseMessaging.onMessage.map(_fromRemote);

  @override
  Stream<PushMessage> get onMessageOpenedApp =>
      FirebaseMessaging.onMessageOpenedApp.map(_fromRemote);

  @override
  Future<PushMessage?> getInitialMessage() async {
    final m = await _fm.getInitialMessage();
    return m == null ? null : _fromRemote(m);
  }
}

/// [PushNotifier] over `flutter_local_notifications`.
class LocalPushNotifier implements PushNotifier {
  LocalPushNotifier([FlutterLocalNotificationsPlugin? plugin])
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;
  final _taps = StreamController<PushMessage>.broadcast();
  final _names = {for (final c in kPushChannels) c.id: c.nameAr};

  @override
  Stream<PushMessage> get onTap => _taps.stream;

  @override
  Future<void> init() async {
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('ic_stat_mudarris'),
      ),
      onDidReceiveNotificationResponse: (r) {
        final payload = r.payload;
        if (payload == null || payload.isEmpty) return;
        try {
          final data = jsonDecode(payload) as Map<String, dynamic>;
          _taps.add(
            PushMessage(
              data: {for (final e in data.entries) e.key: '${e.value}'},
            ),
          );
        } on Object {
          // An unreadable payload opens the app only.
        }
      },
    );
  }

  @override
  Future<void> createChannels(List<PushChannel> channels) async {
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    for (final c in channels) {
      await android?.createNotificationChannel(
        AndroidNotificationChannel(
          c.id,
          c.nameAr,
          description: c.descriptionAr,
          importance: Importance.high,
        ),
      );
    }
  }

  @override
  Future<void> show(PushMessage m) {
    final channel = _names.containsKey(m.channelId) ? m.channelId! : 'staff';
    return _plugin.show(
      id:
          (m.id ?? '${DateTime.now().microsecondsSinceEpoch}').hashCode &
          0x7fffffff,
      title: m.title,
      body: m.body,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          channel,
          _names[channel]!,
          importance: Importance.high,
          priority: Priority.high,
          // The same id replaces its banner (a resend), like the server's tag.
          tag: m.id,
          color: mdLight.primary,
        ),
      ),
      payload: jsonEncode(m.data),
    );
  }
}
