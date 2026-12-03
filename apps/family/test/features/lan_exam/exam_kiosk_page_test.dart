import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_family/features/lan_exam/exam_kiosk_page.dart';
import 'package:mudarris_family/features/lan_exam/lan_cubit.dart';
import 'package:mudarris_family/features/lan_exam/lan_discovery.dart';
import 'package:mudarris_family/l10n/gen/app_localizations.dart';
import 'package:mudarris_family/platform/exam_guard.dart';
import 'package:wakelock_plus/wakelock_plus.dart'
    show wakelockPlusPlatformInstance;
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import 'kiosk_harness.dart';

const _server = LanServer(
  ip: '192.168.43.1',
  port: 8080,
  tenantId: 't1',
  examId: 'e1',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late GuardChannel guard;
  late FakeWebPlatform web;
  late FakeWakelock wake;
  late PresenceClient http;
  WebViewPlatform? oldWeb;
  late WakelockPlusPlatformInterface oldWake;

  setUp(() {
    oldWeb = WebViewPlatform.instance;
    oldWake = wakelockPlusPlatformInstance;
    guard = GuardChannel();
    web = FakeWebPlatform();
    WebViewPlatform.instance = web;
    wake = FakeWakelock();
    wakelockPlusPlatformInstance = wake;
    http = PresenceClient();
  });
  tearDown(() {
    guard.dispose();
    if (oldWeb != null) WebViewPlatform.instance = oldWeb;
    wakelockPlusPlatformInstance = oldWake;
  });

  Future<void> open(WidgetTester t, {Uri? url}) async {
    // Unmount before the next test so a late release never lands in it.
    addTearDown(() async {
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    });
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('ar'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: MdTheme.light(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              key: const Key('go'),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => ExamKioskPage(
                    server: _server,
                    examUrl: url ?? Uri.parse('/exam?s=tok123'),
                    guard: ExamGuard(),
                    client: http,
                    pinSettle: Duration.zero,
                  ),
                ),
              ),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.byKey(const Key('go')));
    await t.pump();
    await t.pump();
  }

  Future<void> finishLoad(
    WidgetTester t, [
    String path = '/exam?s=tok123',
  ]) async {
    web.web.delegate!.onFinished!('http://192.168.43.1:8080$path');
    await t.pump();
  }

  Future<void> back(WidgetTester t) async {
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
  }

  bool kioskOpen() => find.byType(ExamKioskPage).evaluate().isNotEmpty;

  testWidgets(
    'opening: secureOn, bindToWifi, startLockTask in order, wakelock on, loads the exam',
    (t) async {
      await open(t);
      expect(guard.calls.take(3), ['secureOn', 'bindToWifi', 'startLockTask']);
      expect(wake.on, isTrue);
      expect(
        web.web.loaded.single.toString(),
        'http://192.168.43.1:8080/exam?s=tok123',
      );
      expect(ExamKioskPage.isOpen, isTrue);
      await back(t);
      await t.pump();
    },
  );

  testWidgets('leaving the app posts left_app with the session in ?s=', (
    t,
  ) async {
    await open(t);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await t.pump();
    expect(http.events, ['left_app']);
    final r = http.log.single;
    expect(r.method, 'POST');
    expect(r.url.toString(), 'http://192.168.43.1:8080/api/presence?s=tok123');
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    expect(http.events, ['left_app', 'visible']);
    expect(
      http.log.every((e) => e.url.queryParameters['s'] == 'tok123'),
      isTrue,
    );
    await back(t);
    await t.pump();
  });

  testWidgets('focus loss then return posts hidden then visible', (t) async {
    await open(t);
    await guard.platformCall('focus', false);
    await t.pump(const Duration(milliseconds: 1600));
    expect(http.events, ['hidden']);
    await guard.platformCall('focus', true);
    await t.pump();
    expect(http.events, ['hidden', 'visible']);
    expect(
      http.log.every((e) => e.url.queryParameters['s'] == 'tok123'),
      isTrue,
    );
    await back(t);
    await t.pump();
  });

  testWidgets('a brief focus blip posts nothing', (t) async {
    await open(t);
    await guard.platformCall('focus', false);
    await t.pump(const Duration(milliseconds: 500));
    await guard.platformCall('focus', true);
    await t.pump(const Duration(seconds: 2));
    expect(http.events, isEmpty);
    await back(t);
    await t.pump();
  });

  testWidgets('split screen posts multi_window', (t) async {
    await open(t);
    await guard.platformCall('multiWindow', true);
    await t.pump();
    expect(http.events, ['multi_window']);
    expect(http.log.single.url.queryParameters['s'], 'tok123');
    await back(t);
    await t.pump();
  });

  testWidgets('back is swallowed while the exam runs', (t) async {
    await open(t);
    web.web.status = '{"inExam":true,"submitted":false}';
    await t.binding.handlePopRoute();
    await t.pump();
    await t.pump();
    expect(kioskOpen(), isTrue);
    expect(guard.calls, isNot(contains('stopLockTask')));
    expect(wake.on, isTrue);
    expect(
      find.text(
        AppLocalizations.of(
          t.element(find.byType(ExamKioskPage)),
        ).kioskCannotExit,
      ),
      findsWidgets,
    );
    // Unknown status fails closed too.
    web.web.status = '{}';
    await t.binding.handlePopRoute();
    await t.pump();
    await t.pump();
    expect(kioskOpen(), isTrue);
    // The exam is over (submitted): back leaves.
    web.web.status = '{"inExam":false,"submitted":true}';
    await t.binding.handlePopRoute();
    await t.pump();
    await t.pump();
    await t.pumpAndSettle();
    expect(kioskOpen(), isFalse);
  });

  testWidgets('navigating to /done exits and releases everything', (t) async {
    await open(t);
    await finishLoad(t, '/done');
    await t.pumpAndSettle();
    expect(kioskOpen(), isFalse);
    final c = guard.calls;
    expect(c, containsAllInOrder(['stopLockTask', 'unbindWifi', 'secureOff']));
    expect(c.where((e) => e == 'stopLockTask'), hasLength(1));
    expect(c.where((e) => e == 'secureOff'), hasLength(1));
    expect(wake.toggles, [true, false]);
    expect(ExamKioskPage.isOpen, isFalse);
  });

  testWidgets('a /done navigation request is not followed, it exits', (
    t,
  ) async {
    await open(t);
    final d = await web.web.delegate!.onNav!(
      const NavigationRequest(
        url: 'http://192.168.43.1:8080/done',
        isMainFrame: true,
      ),
    );
    expect(d, NavigationDecision.prevent);
    await t.pumpAndSettle();
    expect(kioskOpen(), isFalse);
  });

  testWidgets('other hosts are blocked, the exam host is allowed', (t) async {
    await open(t);
    Future<NavigationDecision> nav(String u) async =>
        await web.web.delegate!.onNav!(
          NavigationRequest(url: u, isMainFrame: true),
        );
    expect(await nav('https://example.com/'), NavigationDecision.prevent);
    expect(
      await nav('http://192.168.43.1:8080/api/x'),
      NavigationDecision.navigate,
    );
    await back(t);
    await t.pump();
  });

  testWidgets('closing the route releases the guard even without /done', (
    t,
  ) async {
    await open(t);
    await back(t);
    await t.pumpAndSettle();
    expect(
      guard.calls,
      containsAllInOrder(['stopLockTask', 'unbindWifi', 'secureOff']),
    );
    expect(wake.on, isFalse);
    expect(ExamKioskPage.isOpen, isFalse);
  });

  testWidgets('a main-frame error before the page loads shows retry', (
    t,
  ) async {
    await open(t);
    web.web.delegate!.onError!(
      const WebResourceError(
        errorCode: -6,
        description: 'x',
        errorType: WebResourceErrorType.connect,
        isForMainFrame: true,
      ),
    );
    await t.pump();
    expect(find.byKey(const Key('kiosk-retry')), findsOneWidget);
    await t.tap(find.byKey(const Key('kiosk-retry')));
    await t.pump();
    await t.pump();
    expect(web.web.loaded, hasLength(2));
    await back(t);
    await t.pump();
  });

  testWidgets('openExamKiosk pushes the kiosk on the session URL', (t) async {
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('ar'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: MdTheme.light(),
        home: Builder(
          builder: (context) => TextButton(
            key: const Key('go'),
            onPressed: () => openExamKiosk(
              context,
              LanState(
                phase: LanPhase.ready,
                server: _server,
                examUrl: Uri.parse('http://192.168.43.1:8080/exam?s=abc'),
              ),
            ),
            child: const Text('go'),
          ),
        ),
      ),
    );
    addTearDown(() async {
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    });
    await t.tap(find.byKey(const Key('go')));
    await t.pump();
    await t.pump();
    expect(kioskOpen(), isTrue);
    expect(
      web.web.loaded.single.toString(),
      'http://192.168.43.1:8080/exam?s=abc',
    );
    await finishLoad(t, '/done');
    await t.pumpAndSettle();
    expect(kioskOpen(), isFalse);
  });
}
