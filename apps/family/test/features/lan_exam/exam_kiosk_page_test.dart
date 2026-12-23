import 'dart:async';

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
import 'package:webview_flutter_android/webview_flutter_android.dart'
    show FileSelectorMode, FileSelectorParams;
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

  Future<void> open(
    WidgetTester t, {
    Uri? url,
    FileSelectorHook? fileHook,
    Future<String?> Function()? photo,
  }) async {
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
                    fileSelectorHook: fileHook,
                    photoPicker: photo,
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

  /// The route is popped from outside (the kiosk swallows the back button).
  Future<void> closeRoute(WidgetTester t) async {
    t.state<NavigatorState>(find.byType(Navigator).first).pop();
    await t.pumpAndSettle();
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
    await closeRoute(t);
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
    await closeRoute(t);
  });

  testWidgets('a brief focus blip posts nothing', (t) async {
    await open(t);
    await guard.platformCall('focus', false);
    await t.pump(const Duration(milliseconds: 500));
    await guard.platformCall('focus', true);
    await t.pump(const Duration(seconds: 2));
    expect(http.events, isEmpty);
    await closeRoute(t);
  });

  testWidgets('split screen posts multi_window', (t) async {
    await open(t);
    await guard.platformCall('multiWindow', true);
    await t.pump();
    expect(http.events, ['multi_window']);
    expect(http.log.single.url.queryParameters['s'], 'tok123');
    await closeRoute(t);
  });

  testWidgets('back is always swallowed, whatever the page says', (t) async {
    await open(t);
    final msg = AppLocalizations.of(
      t.element(find.byType(ExamKioskPage)),
    ).kioskCannotExit;
    // The old status hook no longer opens the door (waiting room, submitted,
    // blocked, unknown).
    for (final st in [
      '{"inExam":false,"submitted":false}',
      '{"inExam":false,"submitted":true}',
      '{"inExam":true,"submitted":false}',
      '{}',
    ]) {
      web.web.status = st;
      await back(t);
      expect(kioskOpen(), isTrue, reason: st);
    }
    expect(find.text(msg), findsWidgets);
    expect(guard.calls, isNot(contains('stopLockTask')));
    expect(wake.on, isTrue);
    expect(web.web.scripts.where((e) => e.contains('examAppStatus')), isEmpty);
    await closeRoute(t);
  });

  testWidgets('navigating to /done exits and releases everything', (t) async {
    await open(t);
    await finishLoad(t, '/done?s=tok123&reason=submitted');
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
    await closeRoute(t);
  });

  testWidgets('closing the route releases the guard even without /done', (
    t,
  ) async {
    await open(t);
    await closeRoute(t);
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
    // The page has slid in.
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('kiosk-retry')), findsOneWidget);
    await t.tap(find.byKey(const Key('kiosk-retry')));
    await t.pump();
    await t.pump();
    expect(web.web.loaded, hasLength(2));
    await closeRoute(t);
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
    await finishLoad(t, '/done?s=tok123&reason=submitted');
    await t.pumpAndSettle();
    expect(kioskOpen(), isFalse);
  });

  String done(String reason, {String origin = 'http://192.168.43.1:8080'}) =>
      '$origin/done?s=tok123&reason=$reason';

  Future<NavigationDecision> nav(String u, {bool main = true}) async =>
      await web.web.delegate!.onNav!(
        NavigationRequest(url: u, isMainFrame: main),
      );

  for (final e in {
    'submitted': 'تم تسليم الامتحان',
    'timed_out': 'انتهى وقت الامتحان',
    'blocked': 'المدرس أوقفك عن الامتحان',
    'ended': 'المدرس أنهى الامتحان',
    'weird': 'خلص الامتحان',
  }.entries) {
    testWidgets('/done?reason=${e.key} exits with an Arabic result line', (
      t,
    ) async {
      await open(t);
      await finishLoad(t, '/done?s=tok123&reason=${e.key}');
      await t.pumpAndSettle();
      expect(kioskOpen(), isFalse);
      expect(find.text(e.value), findsOneWidget);
      expect(guard.calls, contains('stopLockTask'));
    });
  }

  testWidgets('navigation must match scheme, host and port exactly', (t) async {
    await open(t);
    expect(
      await nav('https://192.168.43.1:8080/exam'),
      NavigationDecision.prevent,
    );
    expect(
      await nav('http://192.168.43.1:9999/exam'),
      NavigationDecision.prevent,
    );
    expect(
      await nav('http://192.168.43.2:8080/exam'),
      NavigationDecision.prevent,
    );
    expect(
      await nav('http://192.168.43.1:8080/exam'),
      NavigationDecision.navigate,
    );
    // A /done elsewhere never exits.
    for (final o in [
      'https://192.168.43.1:8080',
      'http://192.168.43.1:9999',
      'http://evil.example',
    ]) {
      expect(
        await nav(done('submitted', origin: o)),
        NavigationDecision.prevent,
      );
    }
    await t.pump();
    expect(kioskOpen(), isTrue);
    expect(guard.calls, isNot(contains('stopLockTask')));
    await closeRoute(t);
  });

  testWidgets('/done in a subframe does not exit', (t) async {
    await open(t);
    await nav(done('submitted'), main: false);
    await t.pump();
    expect(kioskOpen(), isTrue);
    await closeRoute(t);
  });

  group('escape hatch', () {
    const exitKey = Key('kiosk-exit');
    const mainError = WebResourceError(
      errorCode: -6,
      description: 'x',
      errorType: WebResourceErrorType.connect,
      isForMainFrame: true,
    );

    testWidgets('not shown on a healthy exam page', (t) async {
      await open(t);
      await finishLoad(t);
      await t.pump(const Duration(seconds: 40));
      expect(find.byKey(exitKey), findsNothing);
      await closeRoute(t);
    });

    testWidgets('a load error for 15 s shows exit; tapping releases', (
      t,
    ) async {
      await open(t);
      web.web.delegate!.onError!(mainError);
      await t.pump(const Duration(seconds: 14));
      expect(find.byKey(exitKey), findsNothing);
      await t.pump(const Duration(seconds: 2));
      expect(find.byKey(exitKey), findsOneWidget);
      await t.tap(find.byKey(exitKey));
      await t.pumpAndSettle();
      expect(kioskOpen(), isFalse);
      expect(
        guard.calls,
        containsAllInOrder(['stopLockTask', 'unbindWifi', 'secureOff']),
      );
      expect(wake.on, isFalse);
    });

    testWidgets('server unreachable (ping fails) for 15 s shows exit', (
      t,
    ) async {
      await open(t);
      await finishLoad(t);
      http.down = true;
      await t.pump(const Duration(seconds: 6)); // first failed ping at 5 s
      expect(http.pings, greaterThan(0));
      expect(find.byKey(exitKey), findsNothing);
      await t.pump(const Duration(seconds: 15));
      expect(find.byKey(exitKey), findsOneWidget);
      await closeRoute(t);
    });

    testWidgets('a server that comes back in time clears the countdown', (
      t,
    ) async {
      await open(t);
      await finishLoad(t);
      http.down = true;
      await t.pump(const Duration(seconds: 6));
      http.down = false;
      await t.pump(const Duration(seconds: 5)); // a good ping resets
      await t.pump(const Duration(seconds: 30));
      expect(find.byKey(exitKey), findsNothing);
      await closeRoute(t);
    });

    testWidgets('sitting on the login page for 15 s shows exit', (t) async {
      await open(t);
      await finishLoad(t, '/');
      await t.pump(const Duration(seconds: 14));
      expect(find.byKey(exitKey), findsNothing);
      await t.pump(const Duration(seconds: 2));
      expect(find.byKey(exitKey), findsOneWidget);
      await closeRoute(t);
    });

    testWidgets('reaching the exam page again cancels the login countdown', (
      t,
    ) async {
      await open(t);
      await finishLoad(t, '/');
      await t.pump(const Duration(seconds: 10));
      await finishLoad(t, '/exam?s=tok123');
      await t.pump(const Duration(seconds: 30));
      expect(find.byKey(exitKey), findsNothing);
      await closeRoute(t);
    });
  });

  group('open race', () {
    testWidgets('popped while bindToWifi is pending: nothing stays acquired', (
      t,
    ) async {
      guard.gates['bindToWifi'] = Completer<void>();
      await open(t);
      expect(guard.calls, ['secureOn', 'bindToWifi']);
      t.state<NavigatorState>(find.byType(Navigator).first).pop();
      await t.pump();
      guard.gates['bindToWifi']!.complete();
      await t.pumpAndSettle();
      // Whatever was acquired is released after its acquisition, and nothing
      // is acquired once the page is gone.
      final c = guard.calls;
      expect(
        c.lastIndexOf('stopLockTask'),
        greaterThan(c.indexOf('bindToWifi')),
      );
      expect(c.lastIndexOf('unbindWifi'), greaterThan(c.indexOf('bindToWifi')));
      expect(c.lastIndexOf('secureOff'), greaterThan(c.indexOf('secureOn')));
      expect(c.indexOf('startLockTask'), -1);
      expect(wake.on, isFalse);
      expect(wake.toggles.where((e) => e), isEmpty);
    });

    testWidgets(
      'popped while startLockTask is pending: lock and wakelock undone',
      (t) async {
        guard.gates['startLockTask'] = Completer<void>();
        await open(t);
        t.state<NavigatorState>(find.byType(Navigator).first).pop();
        await t.pump();
        guard.gates['startLockTask']!.complete();
        await t.pumpAndSettle();
        final c = guard.calls;
        expect(c.last, 'secureOff');
        expect(
          c.lastIndexOf('stopLockTask'),
          greaterThan(c.indexOf('startLockTask')),
        );
        expect(wake.on, isFalse);
        expect(web.controllers, isEmpty);
      },
    );
  });

  testWidgets('the guard channel handler is cleared on dispose', (t) async {
    await open(t);
    await closeRoute(t);
    final before = http.log.length;
    await guard.platformCall('multiWindow', true);
    await t.pump(const Duration(seconds: 2));
    expect(http.log.length, before);
  });

  group('essay photos', () {
    Future<List<String>> Function(FileSelectorParams)? onFile;
    const params = FileSelectorParams(
      isCaptureEnabled: true,
      acceptTypes: ['image/*'],
      filenameHint: null,
      mode: FileSelectorMode.open,
    );

    testWidgets('file selector opens the camera with the lock paused', (
      t,
    ) async {
      final order = <String>[];
      await open(
        t,
        fileHook: (c, cb) async => onFile = cb,
        photo: () async {
          order.add('picker:${guard.calls.length}');
          return '/tmp/shot.jpg';
        },
      );
      expect(onFile, isNotNull);
      final before = guard.calls.length;
      final r = await onFile!(params);
      expect(r, [Uri.file('/tmp/shot.jpg').toString()]);
      final c = guard.calls.sublist(before);
      expect(
        c,
        containsAllInOrder(['isLocked', 'stopLockTask', 'startLockTask']),
      );
      expect(
        order.single,
        'picker:${before + 2}',
      ); // after isLocked, stopLockTask
      expect(
        web.web.scripts,
        containsAllInOrder(['window.examAppCapture && examAppCapture(true)']),
      );
      await t.pump(const Duration(seconds: 3));
      expect(
        web.web.scripts.last,
        'window.examAppCapture && examAppCapture(false)',
      );
      await closeRoute(t);
    });

    testWidgets('leaving for the camera is not reported as left_app', (
      t,
    ) async {
      await open(
        t,
        fileHook: (c, cb) async => onFile = cb,
        photo: () async {
          t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
          await guard.platformCall('focus', false);
          return null;
        },
      );
      final r = await onFile!(params);
      expect(r, isEmpty);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pump(const Duration(seconds: 3));
      expect(http.events, isEmpty);
      await closeRoute(t);
    });

    testWidgets('a picker that throws gives no file and restores the lock', (
      t,
    ) async {
      await open(
        t,
        fileHook: (c, cb) async => onFile = cb,
        photo: () async => throw StateError('no camera'),
      );
      final before = guard.calls.length;
      expect(await onFile!(params), isEmpty);
      expect(guard.calls.sublist(before), contains('startLockTask'));
      await t.pump(const Duration(seconds: 3));
      await closeRoute(t);
    });
  });
}
