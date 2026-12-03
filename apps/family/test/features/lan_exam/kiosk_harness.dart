import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

/// Records every platform call of the exam guard channel, in order.
class GuardChannel {
  GuardChannel() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          await gates[call.method]?.future;
          return switch (call.method) {
            'isLocked' => locked,
            'isInMultiWindow' => false,
            _ => true,
          };
        });
  }
  static const channel = MethodChannel('online.mudarris.family/exam_guard');
  final List<String> calls = [];
  bool locked = true;

  /// A call to this method waits until its completer completes.
  final Map<String, Completer<void>> gates = {};

  /// The platform tells Dart something (focus / multiWindow).
  Future<void> platformCall(String method, Object? args) async {
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall(method, args),
          ),
          (_) {},
        );
  }

  void dispose() => TestDefaultBinaryMessengerBinding
      .instance
      .defaultBinaryMessenger
      .setMockMethodCallHandler(channel, null);
}

/// A wakelock platform that remembers its last state.
class FakeWakelock extends WakelockPlusPlatformInterface
    with MockPlatformInterfaceMixin {
  final List<bool> toggles = [];
  bool get on => toggles.isNotEmpty && toggles.last;
  @override
  Future<void> toggle({required bool enable}) async => toggles.add(enable);
  @override
  Future<bool> get enabled async => on;
}

class FakeNavDelegate extends PlatformNavigationDelegate {
  FakeNavDelegate(super.params) : super.implementation();
  NavigationRequestCallback? onNav;
  PageEventCallback? onFinished;
  WebResourceErrorCallback? onError;

  @override
  Future<void> setOnNavigationRequest(NavigationRequestCallback cb) async =>
      onNav = cb;
  @override
  Future<void> setOnPageStarted(PageEventCallback cb) async {}
  @override
  Future<void> setOnPageFinished(PageEventCallback cb) async => onFinished = cb;
  @override
  Future<void> setOnHttpError(HttpResponseErrorCallback cb) async {}
  @override
  Future<void> setOnProgress(ProgressCallback cb) async {}
  @override
  Future<void> setOnWebResourceError(WebResourceErrorCallback cb) async =>
      onError = cb;
  @override
  Future<void> setOnUrlChange(UrlChangeCallback cb) async {}
  @override
  Future<void> setOnHttpAuthRequest(HttpAuthRequestCallback cb) async {}
  @override
  Future<void> setOnSSlAuthError(SslAuthErrorCallback cb) async {}
}

class FakeWebController extends PlatformWebViewController {
  FakeWebController(super.params) : super.implementation();
  final List<Uri> loaded = [];
  final List<String> scripts = [];
  FakeNavDelegate? delegate;

  /// What `examAppStatus()` answers.
  String status = '{"inExam":false,"submitted":false}';

  @override
  Future<void> setJavaScriptMode(JavaScriptMode m) async {}
  @override
  Future<void> setBackgroundColor(Color c) async {}
  @override
  Future<void> setUserAgent(String? ua) async {}
  @override
  Future<String?> getUserAgent() async => 'UA';
  @override
  Future<void> addJavaScriptChannel(JavaScriptChannelParams p) async {}
  @override
  Future<void> setPlatformNavigationDelegate(
    PlatformNavigationDelegate d,
  ) async => delegate = d as FakeNavDelegate;
  @override
  Future<void> loadRequest(LoadRequestParams p) async => loaded.add(p.uri);
  @override
  Future<void> reload() async => loaded.add(loaded.last);
  @override
  Future<void> runJavaScript(String s) async => scripts.add(s);
  @override
  Future<Object> runJavaScriptReturningResult(String s) async {
    scripts.add(s);
    return status;
  }
}

class FakeWebWidget extends PlatformWebViewWidget {
  FakeWebWidget(super.params) : super.implementation();
  @override
  Widget build(BuildContext context) => const SizedBox(key: Key('fake-web'));
}

class FakeWebPlatform extends WebViewPlatform {
  final List<FakeWebController> controllers = [];
  FakeWebController get web => controllers.last;
  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) {
    final c = FakeWebController(params);
    controllers.add(c);
    return c;
  }

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) => FakeNavDelegate(params);

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) => FakeWebWidget(params);
}

/// Records presence posts.
class PresenceClient extends http.BaseClient {
  final List<({String method, Uri url, String body})> log = [];
  int status = 200;

  /// Every request fails like an unreachable server.
  bool down = false;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final body = request is http.Request ? request.body : '';
    log.add((method: request.method, url: request.url, body: body));
    if (down) throw const SocketException('unreachable');
    return http.StreamedResponse(Stream.value(const <int>[]), status);
  }

  /// Reachability checks (`GET /api/lan-proof`).
  int get pings => log.where((r) => r.url.path == '/api/lan-proof').length;

  List<String> get events => [
    for (final r in log)
      if (r.url.path == '/api/presence')
        RegExp(r'"event":"(\w+)"').firstMatch(r.body)!.group(1)!,
  ];
}
