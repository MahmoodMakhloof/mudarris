import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:mudarris_design/mudarris_design.dart';

import 'push.dart';

/// The real Firebase. Nothing here touches a platform channel until [initialize]
/// runs, and [initialize] only runs when push is configured.
class PlatformFirebase implements FirebaseFacade {
  FirebaseMessaging get _m => FirebaseMessaging.instance;

  @override
  Future<void> initialize(FirebaseConfig c) async {
    if (Firebase.apps.isEmpty) await Firebase.initializeApp(options: c.options);
  }

  @override
  Future<void> setBackgroundHandler() async =>
      FirebaseMessaging.onBackgroundMessage(familyPushBackgroundHandler);

  @override
  Future<bool> requestPermission() async {
    // Android 13+ asks for POST_NOTIFICATIONS here.
    final s = await _m.requestPermission();
    return s.authorizationStatus == AuthorizationStatus.authorized ||
        s.authorizationStatus == AuthorizationStatus.provisional;
  }

  @override
  Future<String?> getToken() => _m.getToken();
  @override
  Stream<String> get onTokenRefresh => _m.onTokenRefresh;
  @override
  Stream<RemoteMessage> get onMessage => FirebaseMessaging.onMessage;
  @override
  Stream<RemoteMessage> get onMessageOpenedApp =>
      FirebaseMessaging.onMessageOpenedApp;
  @override
  Future<RemoteMessage?> getInitialMessage() => _m.getInitialMessage();
}

/// `flutter_local_notifications` behind [LocalNotifier].
class PlatformLocalNotifier implements LocalNotifier {
  final _plugin = FlutterLocalNotificationsPlugin();

  AndroidFlutterLocalNotificationsPlugin? get _android => _plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();

  @override
  Future<void> init(void Function(String? payload) onTap) async {
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('ic_stat_mudarris'),
      ),
      onDidReceiveNotificationResponse: (r) => onTap(r.payload),
    );
    await _android?.requestNotificationsPermission();
  }

  @override
  Future<void> createChannels(List<PushChannel> channels) async {
    for (final c in channels) {
      await _android?.createNotificationChannel(
        AndroidNotificationChannel(
          c.id,
          c.name,
          description: c.description,
          importance: Importance.high,
        ),
      );
    }
  }

  @override
  Future<void> show({
    required int id,
    required String title,
    String? body,
    required String channelId,
    required String payload,
  }) => _plugin.show(
    id: id,
    title: title,
    body: body,
    notificationDetails: NotificationDetails(
      android: AndroidNotificationDetails(
        channelId,
        channelId,
        importance: Importance.high,
        priority: Priority.high,
        color: mdLight.primary,
        styleInformation: BigTextStyleInformation(body ?? ''),
      ),
    ),
    payload: payload,
  );

  @override
  Future<String?> launchPayload() async {
    final d = await _plugin.getNotificationAppLaunchDetails();
    return (d?.didNotificationLaunchApp ?? false)
        ? d!.notificationResponse?.payload
        : null;
  }
}
