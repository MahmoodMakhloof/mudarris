import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_api/testing.dart';
import 'package:mudarris_family/app/di.dart';
import 'package:mudarris_family/data/app_lifecycle_refresher.dart';
import 'package:mudarris_family/data/child_groups.dart';
import 'package:mudarris_family/data/family_read_repository.dart';
import 'package:mudarris_family/data/keyring_store.dart';
import 'package:mudarris_family/features/lan_exam/exam_kiosk_page.dart';
import 'package:mudarris_family/features/lan_exam/lan_discovery.dart';
import 'package:mudarris_family/features/notifications/notification_links.dart';
import 'package:mudarris_family/l10n/gen/app_localizations.dart';
import 'package:mudarris_family/platform/exam_open.dart';
import 'package:mudarris_family/platform/push.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import '../features/lan_exam/kiosk_harness.dart';
import '../support/ffi_db_opener.dart';

class FakeFirebase implements FirebaseFacade {
  final calls = <String>[];
  String? token = 'fcm-1';
  final refresh = StreamController<String>.broadcast();
  final messages = StreamController<RemoteMessage>.broadcast();
  final opened = StreamController<RemoteMessage>.broadcast();
  RemoteMessage? initial;
  FirebaseConfig? initializedWith;

  @override
  Future<void> initialize(FirebaseConfig c) async {
    calls.add('initialize');
    initializedWith = c;
  }

  @override
  Future<void> setBackgroundHandler() async => calls.add('background');
  @override
  Future<bool> requestPermission() async {
    calls.add('permission');
    return true;
  }

  @override
  Future<String?> getToken() async {
    calls.add('getToken');
    return token;
  }

  @override
  Stream<String> get onTokenRefresh => refresh.stream;
  @override
  Stream<RemoteMessage> get onMessage => messages.stream;
  @override
  Stream<RemoteMessage> get onMessageOpenedApp => opened.stream;
  @override
  Future<RemoteMessage?> getInitialMessage() async => initial;
}

class Shown {
  Shown(this.title, this.body, this.channelId, this.payload);
  final String title;
  final String? body;
  final String channelId;
  final String payload;
}

class FakeLocal implements LocalNotifier {
  final calls = <String>[];
  final shown = <Shown>[];
  void Function(String?)? onTap;
  String? launch;
  List<String> channels = [];

  @override
  Future<void> init(void Function(String? payload) onTap) async {
    calls.add('init');
    this.onTap = onTap;
  }

  @override
  Future<void> createChannels(List<PushChannel> c) async {
    calls.add('channels');
    channels = [for (final x in c) x.id];
  }

  @override
  Future<void> show({
    required int id,
    required String title,
    String? body,
    required String channelId,
    required String payload,
  }) async => shown.add(Shown(title, body, channelId, payload));

  @override
  Future<String?> launchPayload() async => launch;
}

const config = FirebaseConfig(
  apiKey: 'k',
  appId: 'a',
  projectId: 'p',
  senderId: 's',
);

RemoteMessage msg(
  String id, {
  String? tenant,
  String? student,
  String? audience = 'both',
  String kind = 'homework',
  Map<String, String> extra = const {},
}) => RemoteMessage(
  data: {
    'notificationId': id,
    'kind': kind,
    'tenantId': ?tenant,
    'studentId': ?student,
    'audience': ?audience,
    ...extra,
  },
  notification: const RemoteNotification(title: 'عنوان', body: 'نص'),
);

class Rig {
  late FakeFamilyApi fake;
  final fb = FakeFirebase();
  final local = FakeLocal();
  final log = <String>[];
  int putStatus = 204;
  late List<KeyEntry> entries;
  FamilyPush? _push;
  FamilyPush get push => _push!;
  late VisibleRoutes visible;
  var foreground = true;
  final links = <NotificationLink>[];

  Iterable<String> puts() => log.where((l) => l.startsWith('PUT '));

  Future<void> boot(
    List<({FamilyScope scope, String tenant, String student})> specs, {
    FirebaseConfig? cfg = config,
  }) async {
    fake = FakeFamilyApi();
    final codes = [
      for (final s in specs)
        fake.issueCode(
          s.scope,
          tenantId: s.tenant,
          studentId: s.student,
          bodies: {
            '/family/home': {'x': 1},
            '/family/notifications': {
              'items': <Object>[],
              'unseen': 0,
              'next': null,
            },
          },
        ),
    ];
    final client = MockClient((req) async {
      log.add('${req.method} ${req.url.path}');
      if (req.url.path.endsWith('/family/push-token')) {
        return http.Response('', putStatus);
      }
      final copy = http.Request(req.method, req.url)
        ..headers.addAll(req.headers)
        ..bodyBytes = req.bodyBytes;
      return http.Response.fromStream(await fake.client.send(copy));
    });
    await resetDependencies();
    await configureDependencies(
      opener: FfiDbOpener(),
      secureKv: FakeSecureKv(),
      httpClient: client,
      apiBaseUrl: 'https://mudarris.online/api',
      deviceName: () async => null,
    );
    entries = [];
    for (final c in codes) {
      final e = await getIt<KeyringStore>().add(
        await getIt<FamilyApi>().redeem(c),
        c,
      );
      await getIt<ChildGroups>().assign(e);
      entries.add((await getIt<KeyringStore>().byId(e.entryId))!);
    }
    visible = getIt<VisibleRoutes>();
    log.clear();
    _push = FamilyPush(
      firebase: fb,
      local: local,
      keyring: getIt<KeyringStore>(),
      api: getIt<FamilyApi>(),
      reads: getIt<FamilyReadRepository>(),
      visible: visible,
      db: getIt<Database>(),
      config: cfg,
      isForeground: () => foreground,
      onLink: links.add,
    );
  }
}

({FamilyScope scope, String tenant, String student}) spec(
  FamilyScope s,
  String t,
  String st,
) => (scope: s, tenant: t, student: st);

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 50));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Rig r;
  setUp(() {
    r = Rig();
    ExamOpen.isOpen = false;
  });
  tearDown(() async {
    await r._push?.dispose();
    await resetDependencies();
  });

  test('empty defines: init is false and Firebase is never touched', () async {
    await r.boot([spec(FamilyScope.parent, 't1', 's1')], cfg: null);
    expect(await r.push.init(), isFalse);
    expect(r.fb.calls, isEmpty);
    expect(r.local.calls, isEmpty);
    expect(r.log, isEmpty);
  });

  test(
    'init registers the token on every key and refresh re-registers',
    () async {
      await r.boot([
        spec(FamilyScope.parent, 't1', 's1'),
        spec(FamilyScope.student, 't2', 's2'),
      ]);
      expect(await r.push.init(), isTrue);
      expect(r.fb.initializedWith, config);
      expect(
        r.fb.calls,
        containsAll(['initialize', 'background', 'permission']),
      );
      expect(r.local.channels, containsAll(['money', 'school']));
      expect(r.puts(), hasLength(2));
      for (final e in await getIt<KeyringStore>().entries()) {
        expect(e.pushRegistered, isTrue);
      }
      r.log.clear();
      r.fb.refresh.add('fcm-2');
      await settle();
      expect(r.puts(), hasLength(2));
    },
  );

  test('a 401 on PUT drops local state only, with no DELETE (P4-3)', () async {
    await r.boot([spec(FamilyScope.parent, 't1', 's1')]);
    r.putStatus = 401;
    await r.push.init();
    expect(await getIt<KeyringStore>().entries(), isEmpty);
    expect(r.log.where((l) => l.startsWith('DELETE')), isEmpty);
  });

  test('unknown tenant or student: no notification', () async {
    await r.boot([spec(FamilyScope.parent, 't1', 's1')]);
    await r.push.init();
    await r.push.onMessage(msg('n1', tenant: 'zz', student: 's1'));
    await r.push.onMessage(msg('n2', tenant: 't1', student: 'zz'));
    expect(r.local.shown, isEmpty);
  });

  test('a duplicate id shows one notification', () async {
    await r.boot([spec(FamilyScope.parent, 't1', 's1')]);
    await r.push.init();
    await r.push.onMessage(msg('n1', tenant: 't1', student: 's1'));
    await r.push.onMessage(msg('n1', tenant: 't1', student: 's1'));
    expect(r.local.shown, hasLength(1));
  });

  test('concurrent duplicates still show one', () async {
    await r.boot([spec(FamilyScope.parent, 't1', 's1')]);
    await r.push.init();
    await Future.wait([
      r.push.onMessage(msg('n1', tenant: 't1', student: 's1')),
      r.push.onMessage(msg('n1', tenant: 't1', student: 's1')),
    ]);
    expect(r.local.shown, hasLength(1));
  });

  test('audience routing by scope', () async {
    await r.boot([spec(FamilyScope.student, 't1', 's1')]);
    await r.push.init();
    await r.push.onMessage(
      msg('a', tenant: 't1', student: 's1', audience: 'parent'),
    );
    expect(r.local.shown, isEmpty);
    await r.push.onMessage(
      msg('b', tenant: 't1', student: 's1', audience: 'student'),
    );
    await r.push.onMessage(
      msg('c', tenant: 't1', student: 's1', audience: 'both'),
    );
    expect(r.local.shown, hasLength(2));
    await r.push.onMessage(
      msg('d', tenant: 't1', student: 's1', audience: null),
    );
    expect(r.local.shown, hasLength(2), reason: 'no audience fails closed');
  });

  test(
    'payment_recorded never shows on a student key, even for both',
    () async {
      await r.boot([spec(FamilyScope.student, 't1', 's1')]);
      await r.push.init();
      for (final a in ['both', 'student', 'parent']) {
        await r.push.onMessage(
          msg(
            'pay-$a',
            tenant: 't1',
            student: 's1',
            audience: a,
            kind: 'payment_recorded',
          ),
        );
      }
      expect(r.local.shown, isEmpty);
    },
  );

  test('not in foreground or exam open: refresh but no banner', () async {
    await r.boot([spec(FamilyScope.parent, 't1', 's1')]);
    await r.push.init();
    r.foreground = false;
    await r.push.onMessage(msg('a', tenant: 't1', student: 's1'));
    r.foreground = true;
    ExamOpen.isOpen = true;
    await r.push.onMessage(msg('b', tenant: 't1', student: 's1'));
    expect(r.local.shown, isEmpty);
    ExamOpen.isOpen = false;
    await r.push.onMessage(msg('c', tenant: 't1', student: 's1'));
    expect(r.local.shown, hasLength(1));
    expect(r.local.shown.single.channelId, 'school');
  });

  testWidgets('no local notification while the real kiosk page is open', (
    t,
  ) async {
    final guard = GuardChannel();
    final oldWeb = WebViewPlatform.instance;
    WebViewPlatform.instance = FakeWebPlatform();
    addTearDown(() {
      guard.dispose();
      if (oldWeb != null) WebViewPlatform.instance = oldWeb;
    });
    await t.runAsync(() async {
      await r.boot([spec(FamilyScope.parent, 't1', 's1')]);
      await r.push.init();
    });
    r.foreground = true;
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('ar'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ExamKioskPage(
          server: const LanServer(
            ip: '192.168.43.1',
            port: 8080,
            tenantId: 't1',
            examId: 'e1',
          ),
          examUrl: Uri.parse('/exam?s=tok'),
          client: PresenceClient(),
        ),
      ),
    );
    await t.pump();
    expect(ExamKioskPage.isOpen, isTrue);
    await t.runAsync(
      () => r.push.onMessage(msg('k1', tenant: 't1', student: 's1')),
    );
    expect(r.local.shown, isEmpty);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    expect(ExamKioskPage.isOpen, isFalse);
    await t.runAsync(
      () => r.push.onMessage(msg('k2', tenant: 't1', student: 's1')),
    );
    expect(r.local.shown, hasLength(1));
  });

  test('a matched push force-refreshes the visible routes', () async {
    await r.boot([spec(FamilyScope.parent, 't1', 's1')]);
    await r.push.init();
    r.visible.groupId = r.entries.single.groupId;
    r.visible.show('/family/home');
    await getIt<FamilyReadRepository>().refresh(
      r.entries.single.entryId,
      '/family/home',
    );
    r.log.clear();
    await r.push.onMessage(msg('a', tenant: 't1', student: 's1'));
    await settle();
    expect(r.log.where((l) => l.endsWith('/family/home')), hasLength(1));
  });

  test('seen_push keeps 500 rows, dropping the oldest', () async {
    await r.boot([spec(FamilyScope.parent, 't1', 's1')]);
    for (var i = 0; i < 505; i++) {
      await r.push.onMessage(msg('n$i', tenant: 'none', student: 'none'));
    }
    final db = getIt<Database>();
    final rows = await db.query('seen_push');
    expect(rows, hasLength(500));
    final ids = {for (final x in rows) x['notification_id']};
    expect(ids.contains('n0'), isFalse);
    expect(ids.contains('n504'), isTrue);
  });

  test('taps deep-link like the inbox (P4-10)', () async {
    await r.boot([spec(FamilyScope.parent, 't1', 's1')]);
    await r.push.init();
    final e = r.entries.single;
    final home = '/child/${e.groupId}?entry=${e.entryId}';
    r.fb.opened.add(
      msg('a', tenant: 't1', student: 's1', kind: 'daily_summary'),
    );
    await settle();
    expect(r.links.last.location, home);
    r.fb.opened.add(msg('b', tenant: 't1', student: 's1', kind: 'brand_new'));
    await settle();
    expect(r.links.last.location, inboxLocation);
    // A tap on a banner we showed.
    await r.push.onMessage(
      msg('c', tenant: 't1', student: 's1', kind: 'daily_summary'),
    );
    r.local.onTap!(r.local.shown.single.payload);
    await settle();
    expect(r.links.last.location, home);
    // A tap that matches no key goes nowhere.
    final n = r.links.length;
    r.fb.opened.add(msg('d', tenant: 'zz', student: 's1'));
    await settle();
    expect(r.links, hasLength(n));
  });

  test('cold-start tap from FCM or a local banner is delivered', () async {
    await r.boot([spec(FamilyScope.parent, 't1', 's1')]);
    r.fb.initial = msg('a', tenant: 't1', student: 's1', kind: 'daily_summary');
    await r.push.init();
    await settle();
    expect(r.links, hasLength(1));
  });

  test('the background handler is a top-level entry point', () {
    expect(familyPushBackgroundHandler, isA<Function>());
  });
}
