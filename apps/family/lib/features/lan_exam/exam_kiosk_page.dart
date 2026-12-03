import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:mudarris_design/mudarris_design.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../platform/exam_guard.dart';
import '../../platform/exam_open.dart';
import 'lan_cubit.dart';
import 'lan_discovery.dart';

/// Opens the kiosk for a logged-in [LanState] (the connect page's `onReady`),
/// on the root navigator so nothing of the app's shell shows around it.
Future<void> openExamKiosk(BuildContext context, LanState s) async {
  final server = s.server;
  final url = s.examUrl;
  if (server == null || url == null) return;
  final nav = Navigator.of(context, rootNavigator: true);
  await nav.push(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => ExamKioskPage(server: server, examUrl: url),
    ),
  );
  // The exam is over: leave the connect page too.
  if (context.mounted && Navigator.of(context).canPop()) {
    Navigator.of(context).pop();
  }
}

/// The exam itself: the teacher's exam page (the same one browsers get) inside
/// a protected shell. Screenshots are blocked (FLAG_SECURE, only while this
/// page is open), the phone is pinned to the app, the process is bound to the
/// hotspot's Wi-Fi, and leaving or split-screen is reported to the teacher
/// through `POST /api/presence` (docs/LAN_EXAM_PROTOCOL.md "Kiosk signals").
class ExamKioskPage extends StatefulWidget {
  const ExamKioskPage({
    super.key,
    required this.server,
    required this.examUrl,
    this.guard,
    this.client,
    this.pinSettle = const Duration(seconds: 10),
  });

  final LanServer server;

  /// The server's `examUrl` (`/exam?s=<session>`), absolute or not.
  final Uri examUrl;

  /// The native guard (a real one when null).
  final ExamGuard? guard;

  /// Sends the presence posts (tests override it).
  final http.Client? client;

  /// Screen pinning shows its own prompt, which takes focus: focus losses in
  /// this window are not "leaving".
  final Duration pinSettle;

  /// An exam is on screen: the app shows no notifications of its own (one
  /// popping up could look like leaving the exam).
  static bool get isOpen => ExamOpen.isOpen;
  static int _openCount = 0;

  @override
  State<ExamKioskPage> createState() => _ExamKioskPageState();
}

class _ExamKioskPageState extends State<ExamKioskPage>
    with WidgetsBindingObserver {
  WebViewController? _web;
  bool _error = false;
  bool _loadedOnce = false;
  bool _connectionLost = false;

  bool _cleaned = false;
  bool _exiting = false;

  /// The app went to the background during the exam.
  bool _left = false;

  /// Focus was lost without pausing and that was reported (`hidden`).
  bool _focusLost = false;
  Timer? _focusTimer;
  Timer? _pinTimer;
  DateTime _ignoreFocusUntil = DateTime.fromMillisecondsSinceEpoch(0);

  late final ExamGuard _guard = widget.guard ?? ExamGuard();
  late final http.Client _http = widget.client ?? http.Client();

  /// The exam page on the server, taking only the path and query of the
  /// server's `examUrl` (never another host).
  Uri get _url => widget.server.base.replace(
    path: widget.examUrl.path,
    query: widget.examUrl.hasQuery ? widget.examUrl.query : null,
  );

  String? get _session => widget.examUrl.queryParameters['s'];

  @override
  void initState() {
    super.initState();
    ExamKioskPage._openCount++;
    ExamOpen.isOpen = true;
    WidgetsBinding.instance.addObserver(this);
    _guard.onMultiWindow = _onMultiWindow;
    _guard.onFocus = _onFocus;
    _open();
  }

  @override
  void dispose() {
    ExamKioskPage._openCount--;
    if (ExamKioskPage._openCount <= 0) {
      ExamKioskPage._openCount = 0;
      ExamOpen.isOpen = false;
    }
    WidgetsBinding.instance.removeObserver(this);
    _focusTimer?.cancel();
    _pinTimer?.cancel();
    _guard.onMultiWindow = null;
    _guard.onFocus = null;
    unawaited(_release());
    if (widget.client == null) _http.close();
    super.dispose();
  }

  /// Every exit path (done, ended, back out, dispose) ends here, once.
  Future<void> _release() async {
    if (_cleaned) return;
    _cleaned = true;
    await _guard.stopLockTask();
    await _guard.unbindWifi();
    await _guard.secureOff();
    try {
      await WakelockPlus.disable();
    } catch (_) {}
  }

  Future<void> _open() async {
    setState(() => _error = false);
    await _guard.secureOn();
    await _guard.bindToWifi();
    _ignoreFocusUntil = DateTime.now().add(widget.pinSettle);
    await _guard.startLockTask();
    try {
      await WakelockPlus.enable();
    } catch (_) {}
    if (!mounted) return;
    _pinTimer = Timer(const Duration(seconds: 2), _reportPinned);
    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (req) {
            final uri = Uri.tryParse(req.url);
            // Stay on the teacher's phone: no links out of the exam.
            if (uri == null || uri.host != widget.server.ip) {
              return NavigationDecision.prevent;
            }
            if (_isDone(uri)) {
              _finish();
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
          onPageFinished: (url) {
            _loadedOnce = true;
            if (_connectionLost && mounted) {
              setState(() => _connectionLost = false);
            }
            final uri = Uri.tryParse(url);
            if (uri != null && _isDone(uri)) _finish();
          },
          onWebResourceError: (e) {
            if (e.isForMainFrame != true || !mounted) return;
            setState(() {
              if (_loadedOnce) {
                _connectionLost = true;
              } else {
                _error = true;
              }
            });
          },
        ),
      );
    await controller.loadRequest(_url);
    if (mounted) setState(() => _web = controller);
  }

  bool _isDone(Uri u) => u.path == '/done' || u.path.startsWith('/done/');

  Future<void> _retry() async {
    final web = _web;
    if (web == null) return _open();
    setState(() {
      _error = false;
      _connectionLost = false;
    });
    await _guard.bindToWifi();
    await web.reload();
  }

  Future<void> _js(String script) async {
    try {
      await _web?.runJavaScript(script);
    } catch (_) {}
  }

  Future<void> _reportPinned() async {
    final pinned = await _guard.isLocked();
    await _js('window.examAppPinned && examAppPinned($pinned)');
    if (await _guard.isInMultiWindow()) _onMultiWindow(true);
  }

  Future<Map<String, dynamic>> _status() async {
    try {
      final raw = await _web?.runJavaScriptReturningResult(
        'window.examAppStatus ? examAppStatus() : "{}"',
      );
      var s = raw is String ? raw : raw?.toString() ?? '{}';
      // Android returns the string JSON-quoted.
      if (s.startsWith('"')) s = jsonDecode(s) as String;
      return jsonDecode(s) as Map<String, dynamic>;
    } catch (_) {
      return const {};
    }
  }

  /// `POST /api/presence?s=<session>`; best effort (the page reports too).
  Future<void> _post(String event) async {
    final s = _session;
    if (s == null || s.isEmpty) return;
    try {
      await _http
          .post(
            widget.server.base.replace(
              path: '/api/presence',
              queryParameters: {'s': s},
            ),
            headers: const {'content-type': 'application/json'},
            body: jsonEncode({'event': event}),
          )
          .timeout(const Duration(seconds: 5));
    } catch (_) {}
  }

  void _onMultiWindow(bool inMultiWindow) {
    _js('window.examAppSplit && examAppSplit($inMultiWindow)');
    if (inMultiWindow) _post('multi_window');
  }

  /// Focus lost without the app pausing: the notification shade or a floating
  /// window over the exam. Brief losses (a system prompt, the app about to
  /// pause) are ignored.
  void _onFocus(bool hasFocus) {
    _focusTimer?.cancel();
    if (hasFocus) {
      if (_focusLost) {
        _focusLost = false;
        _post('visible');
      }
      return;
    }
    if (DateTime.now().isBefore(_ignoreFocusUntil)) return;
    _focusTimer = Timer(const Duration(milliseconds: 1500), () {
      final state = WidgetsBinding.instance.lifecycleState;
      if (_left ||
          state == AppLifecycleState.paused ||
          state == AppLifecycleState.hidden) {
        return;
      }
      _focusLost = true;
      _post('hidden');
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (_left) return;
      _left = true;
      _focusTimer?.cancel();
      _post('left_app');
    } else if (state == AppLifecycleState.resumed && _left) {
      _left = false;
      _post('visible');
    }
  }

  /// The exam is over: release everything and leave.
  Future<void> _finish() async {
    if (_exiting) return;
    _exiting = true;
    await _release();
    if (mounted) Navigator.of(context).pop();
  }

  /// Back: only once the exam is over. An unknown status stays closed.
  Future<void> _tryExit() async {
    final status = await _status();
    if (!mounted) return;
    if (status['inExam'] == false) return _finish();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(AppLocalizations.of(context).kioskCannotExit)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final web = _web;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _tryExit();
      },
      child: Scaffold(
        body: SafeArea(
          child: _error
              ? MdEmptyState(
                  title: l.kioskError,
                  action: MdButton(
                    key: const Key('kiosk-retry'),
                    label: l.lanRetry,
                    onPressed: _retry,
                  ),
                )
              : web == null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CircularProgressIndicator(),
                      const SizedBox(height: MdSpace.s4),
                      Text(l.kioskOpening),
                    ],
                  ),
                )
              : Stack(
                  children: [
                    WebViewWidget(controller: web),
                    if (_connectionLost)
                      PositionedDirectional(
                        start: MdSpace.s3,
                        end: MdSpace.s3,
                        bottom: MdSpace.s3,
                        child: Material(
                          key: const Key('connection-lost'),
                          elevation: 8,
                          borderRadius: BorderRadius.circular(MdRadius.md),
                          child: ListTile(
                            leading: const Icon(Icons.wifi_off_rounded),
                            title: Text(l.kioskLost),
                            trailing: TextButton(
                              onPressed: _retry,
                              child: Text(l.lanRetry),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
        ),
      ),
    );
  }
}
