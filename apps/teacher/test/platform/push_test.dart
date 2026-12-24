import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/features/registrations/registrations_routes.dart';
import 'package:mudarris_teacher/features/subscription/subscription_routes.dart';
import 'package:mudarris_teacher/platform/push.dart';

class _Facade implements FirebaseFacade {
  int initCalls = 0;
  FirebaseOptionsValues? options;
  String? token = 'tok-1';
  final refresh = StreamController<String>.broadcast(sync: true);
  final messages = StreamController<PushMessage>.broadcast(sync: true);
  final opened = StreamController<PushMessage>.broadcast(sync: true);
  PushMessage? initial;

  @override
  Future<void> initializeApp(FirebaseOptionsValues o) async {
    initCalls++;
    options = o;
  }

  @override
  Future<String?> getToken() async => token;
  @override
  Stream<String> get onTokenRefresh => refresh.stream;
  @override
  Stream<PushMessage> get onMessage => messages.stream;
  @override
  Stream<PushMessage> get onMessageOpenedApp => opened.stream;
  @override
  Future<PushMessage?> getInitialMessage() async => initial;
  @override
  Future<void> requestPermission() async {}
}

class _Tokens extends TokenProvider {
  @override
  Future<String?> accessToken() async => 'access';
  @override
  Future<String?> refreshAfter401() async => null;
}

class _Notifier implements PushNotifier {
  final channels = <PushChannel>[];
  final shown = <PushMessage>[];
  int failShows = 0;
  final taps = StreamController<PushMessage>.broadcast(sync: true);

  @override
  Future<void> init() async {}
  @override
  Future<void> createChannels(List<PushChannel> c) async => channels.addAll(c);
  @override
  Future<void> show(PushMessage m) async {
    if (failShows > 0) {
      failShows--;
      throw StateError('permission denied');
    }
    shown.add(m);
  }

  @override
  Stream<PushMessage> get onTap => taps.stream;
}

class _Seen implements SeenIdStore {
  List<String> ids = [];
  @override
  Future<List<String>> load() async => ids;
  @override
  Future<void> save(List<String> v) async => ids = v;
}

PushMessage msg(String id, {String kind = 'payment_due'}) => PushMessage(
  title: 't',
  body: 'b',
  data: {'notificationId': id, 'kind': kind},
);

void main() {
  late _Facade fb;
  late _Notifier notifier;
  late _Seen seen;
  late List<String> tokens;
  late List<String> routes;

  StaffPush make({bool configured = true}) => StaffPush(
    firebase: fb,
    notifier: notifier,
    seen: seen,
    configured: configured,
    options: const FirebaseOptionsValues(
      apiKey: 'k',
      appId: 'a',
      projectId: 'p',
      messagingSenderId: 's',
    ),
    registerToken: (t) async => tokens.add(t),
    openRoute: routes.add,
  );

  setUp(() {
    fb = _Facade();
    notifier = _Notifier();
    seen = _Seen();
    tokens = [];
    routes = [];
  });

  test(
    'with no defines init returns false and never touches Firebase',
    () async {
      final push = make(configured: false);
      expect(await push.init(), isFalse);
      expect(fb.initCalls, 0);
      expect(notifier.channels, isEmpty);
      expect(tokens, isEmpty);
    },
  );

  test('configured init sets up Firebase and the three channels', () async {
    final push = make();
    expect(await push.init(), isTrue);
    expect(fb.options?.projectId, 'p');
    expect(notifier.channels.map((c) => c.id), ['money', 'school', 'staff']);
    expect(notifier.channels.every((c) => c.nameAr.isNotEmpty), isTrue);
  });

  test('the same notificationId twice shows one notification', () async {
    final push = make();
    await push.init();
    fb.messages.add(msg('n1'));
    fb.messages.add(msg('n1'));
    fb.messages.add(msg('n2'));
    await pumpEventQueue();
    expect(notifier.shown.map((m) => m.data['notificationId']), ['n1', 'n2']);
  });

  test('an id is recorded only after show succeeds', () async {
    final push = make();
    await push.init();
    notifier.failShows = 1;
    fb.messages.add(msg('n1'));
    await pumpEventQueue();
    expect(notifier.shown, isEmpty);
    expect(seen.ids, isNot(contains('n1')));
    fb.messages.add(msg('n1'));
    await pumpEventQueue();
    expect(notifier.shown.map((m) => m.data['notificationId']), ['n1']);
    expect(seen.ids, contains('n1'));
  });

  test('only the last 200 ids are kept', () async {
    final push = make();
    await push.init();
    for (var i = 0; i < 205; i++) {
      fb.messages.add(msg('n$i'));
      await pumpEventQueue();
    }
    expect(seen.ids, hasLength(200));
    expect(seen.ids.last, 'n204');
    expect(seen.ids, isNot(contains('n0')));
  });

  test('the token is registered after login and on refresh', () async {
    final push = make();
    await push.init();
    await push.onLogin();
    fb.refresh.add('tok-2');
    await pumpEventQueue();
    expect(tokens, ['tok-1', 'tok-2']);
  });

  test('token registration sends platform android', () async {
    Map<String, dynamic>? body;
    String? path;
    final api = ApiClient(
      baseUrl: Uri.parse('https://example.test/api'),
      tokens: _Tokens(),
      http: MockClient((req) async {
        path = req.url.path;
        body = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response('', 204);
      }),
    );
    final devices = DevicesApi(api);
    final wired = StaffPush(
      firebase: fb,
      notifier: notifier,
      seen: seen,
      configured: true,
      options: const FirebaseOptionsValues(
        apiKey: 'k',
        appId: 'a',
        projectId: 'p',
        messagingSenderId: 's',
      ),
      registerToken: (t) => devices.putPushToken(t),
      openRoute: routes.add,
    );
    await wired.init();
    await wired.onLogin();
    expect(path, '/api/devices/push-token');
    expect(body, {'token': 'tok-1', 'platform': 'android'});
  });

  test('a tap opens what it is about, and else the alerts', () async {
    final push = make();
    await push.init();
    notifier.taps.add(msg('n9', kind: 'pending_registration'));
    fb.opened.add(msg('n10', kind: 'pending_registration'));
    fb.opened.add(msg('n11', kind: 'billing'));
    fb.opened.add(msg('n13', kind: 'something_new'));
    await pumpEventQueue();
    expect(routes, [
      kRegistrationsRoute,
      kRegistrationsRoute,
      kSubscriptionRoute,
      '/alerts',
    ]);
  });

  test('a cold-start tap (getInitialMessage) also routes', () async {
    fb.initial = msg('n12', kind: 'pending_registration');
    final push = make();
    await push.init();
    expect(routes, [kRegistrationsRoute]);
  });
}
