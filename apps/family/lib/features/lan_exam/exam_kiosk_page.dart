import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart'
    show PlatformWebViewController;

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
/// Registers the file-selector callback on the platform controller (the
/// Android one by default; tests replace it).
typedef FileSelectorHook =
    Future<void> Function(
      PlatformWebViewController platform,
      Future<List<String>> Function(FileSelectorParams params) onFile,
    );

Future<void> _androidFileSelector(
  PlatformWebViewController platform,
  Future<List<String>> Function(FileSelectorParams params) onFile,
) async {
  if (platform is AndroidWebViewController) {
    await platform.setOnShowFileSelector(onFile);
  }
}

Future<String?> _cameraShot() async {
  final shot = await ImagePicker().pickImage(
    source: ImageSource.camera,
    maxWidth: 2000,
    imageQuality: 80,
  );
  return shot?.path;
}

/// The exam itself: the teacher's exam page (the same one browsers get) inside
/// a protected shell. Screenshots are blocked (FLAG_SECURE, only while this
/// page is open), the phone is pinned to the app, the process is bound to the
/// hotspot's Wi-Fi, and leaving or split-screen is reported to the teacher
/// through `POST /api/presence` (docs/LAN_EXAM_PROTOCOL.md "Kiosk signals").
///
/// Exit contract (P34-KIOSK): the page leaves only when the WebView navigates
/// to `/done` on the teacher's origin (`reason` = submitted | timed_out |
/// blocked | ended), or through the native «خروج» escape hatch shown when the
/// server has been unreachable / the page failed for 15 s, or the WebView sits
/// on a non-exam page (the login page) for 15 s. Back is always swallowed.
class ExamKioskPage extends StatefulWidget {
  const ExamKioskPage({
    super.key,
    required this.server,
    required this.examUrl,
    this.guard,
    this.client,
    this.pinSettle = const Duration(seconds: 10),
    this.hatchAfter = const Duration(seconds: 15),
    this.fileSelectorHook = _androidFileSelector,
    this.photoPicker,
  });

  final LanServer server;

  /// The server's `examUrl` (`/exam?s=<session>`), absolute or not.
  final Uri examUrl;

  /// The native guard (a real one when null).
  final ExamGuard? guard;

  /// Sends the presence posts and reachability checks (tests override it).
  final http.Client? client;

  /// Screen pinning shows its own prompt, which takes focus: focus losses in
  /// this window are not "leaving".
  final Duration pinSettle;

  /// How long a dead server / login page may last before «خروج» shows.
  final Duration hatchAfter;

  /// Hooks the WebView's file chooser (essay photos) to the camera.
  final FileSelectorHook? fileSelectorHook;

  /// Takes one photo; the path, or null when cancelled.
  final Future<String?> Function()? photoPicker;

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

  bool _disposed = false;
  bool _cleaned = false;
  bool _exiting = false;

  /// The app went to the background during the exam.
  bool _left = false;

  /// The camera (or another system screen we opened) is on top: not "leaving".
  bool _capturing = false;

  /// Focus was lost without pausing and that was reported (`hidden`).
  bool _focusLost = false;
  Timer? _focusTimer;
  Timer? _pinTimer;
  Timer? _captureTimer;
  DateTime _ignoreFocusUntil = DateTime.fromMillisecondsSinceEpoch(0);

  // Escape hatch: two independent countdowns.
  bool _failedLoad = false;
  bool _pageDown = false; // the last main-frame load failed
  bool _pingDown = false; // the reachability check failed
  bool _hatchDown = false;
  bool _hatchPath = false;
  Timer? _downTimer;
  Timer? _pathTimer;
  Timer? _reachTimer;
  bool _pinging = false;

  late final ExamGuard _guard = widget.guard ?? ExamGuard();
  late final http.Client _http = widget.client ?? http.Client();

  /// The exam page on the server, taking only the path and query of the
  /// server's `examUrl` (never another host).
  Uri get _url => widget.server.base.replace(
    path: widget.examUrl.path,
    query: widget.examUrl.hasQuery ? widget.examUrl.query : null,
  );

  String? get _session => widget.examUrl.queryParameters['s'];

  bool get _hatch => _hatchDown || _hatchPath;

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
    _disposed = true;
    ExamKioskPage._openCount--;
    if (ExamKioskPage._openCount <= 0) {
      ExamKioskPage._openCount = 0;
      ExamOpen.isOpen = false;
    }
    WidgetsBinding.instance.removeObserver(this);
    for (final t in [
      _focusTimer,
      _pinTimer,
      _captureTimer,
      _downTimer,
      _pathTimer,
      _reachTimer,
    ]) {
      t?.cancel();
    }
    // Last in the channel's queue: undoes whatever an `_open` still running
    // had acquired (it checks `_disposed` after every await and stops).
    unawaited(_release().whenComplete(_guard.dispose));
    if (widget.client == null) _http.close();
    super.dispose();
  }

  /// Every exit path (done, escape, dispose) ends here, once.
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
    if (_disposed) return;
    await _guard.bindToWifi();
    if (_disposed) return;
    _ignoreFocusUntil = DateTime.now().add(widget.pinSettle);
    await _guard.startLockTask();
    if (_disposed) return;
    try {
      await WakelockPlus.enable();
    } catch (_) {}
    if (_disposed) {
      // Nothing after dispose's release would undo this one.
      try {
        await WakelockPlus.disable();
      } catch (_) {}
      return;
    }
    _pinTimer = Timer(const Duration(seconds: 2), _reportPinned);
    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (req) {
            final uri = Uri.tryParse(req.url);
            // Stay on the teacher's phone: no links out of the exam.
            if (uri == null || !_sameOrigin(uri)) {
              return NavigationDecision.prevent;
            }
            if (_isDone(uri)) {
              if (req.isMainFrame) _finish(uri.queryParameters['reason']);
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
          onPageFinished: _onPageFinished,
          onWebResourceError: (e) {
            if (e.isForMainFrame != true || !mounted) return;
            _failedLoad = true;
            _updateDown(page: true);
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
    final hook = widget.fileSelectorHook;
    if (hook != null) await hook(controller.platform, _pickPhoto);
    if (_disposed) return;
    await controller.loadRequest(_url);
    if (_disposed) return;
    _reachTimer = Timer.periodic(const Duration(seconds: 5), (_) => _ping());
    setState(() => _web = controller);
  }

  bool _sameOrigin(Uri u) =>
      u.scheme == 'http' &&
      u.host == widget.server.ip &&
      (u.hasPort ? u.port : 80) == widget.server.port;

  bool _isDone(Uri u) => u.path == '/done' || u.path.startsWith('/done/');

  void _onPageFinished(String url) {
    _loadedOnce = true;
    final uri = Uri.tryParse(url);
    if (uri != null && _sameOrigin(uri) && _isDone(uri)) {
      _finish(uri.queryParameters['reason']);
      return;
    }
    if (_failedLoad) {
      // The error page also "finishes": that is not a healthy load.
      _failedLoad = false;
    } else {
      _updateDown(page: false);
      if (_connectionLost && mounted) {
        setState(() => _connectionLost = false);
      }
    }
    // Sitting on a non-exam page (the login page, an error page) starts the
    // countdown to the escape button; the exam page cancels it.
    final onExam = uri != null && _sameOrigin(uri) && uri.path == '/exam';
    if (onExam) {
      _pathTimer?.cancel();
      _pathTimer = null;
      if (_hatchPath && mounted) setState(() => _hatchPath = false);
    } else {
      _pathTimer ??= Timer(widget.hatchAfter, () {
        if (mounted) setState(() => _hatchPath = true);
      });
    }
  }

  /// Down since the first of the page failing / the ping failing; up only
  /// when neither is (a server that answers pings but cannot serve the page
  /// is still a dead exam).
  void _updateDown({bool? page, bool? ping}) {
    if (page != null) _pageDown = page;
    if (ping != null) _pingDown = ping;
    final down = _pageDown || _pingDown;
    if (down) {
      _downTimer ??= Timer(widget.hatchAfter, () {
        if (mounted && (_pageDown || _pingDown)) {
          setState(() => _hatchDown = true);
        }
      });
    } else {
      _downTimer?.cancel();
      _downTimer = null;
      if (_hatchDown && mounted) setState(() => _hatchDown = false);
    }
  }

  /// A cheap reachability check: any HTTP answer from the teacher's server
  /// counts, a socket error or timeout does not.
  Future<void> _ping() async {
    if (_pinging || _disposed) return;
    _pinging = true;
    try {
      await _http
          .get(
            widget.server.base.replace(
              path: '/api/lan-proof',
              queryParameters: {'nonce': 'kiosk', 'version': '0'},
            ),
          )
          .timeout(const Duration(seconds: 3));
      if (!_disposed) _updateDown(ping: false);
    } catch (_) {
      if (!_disposed) _updateDown(ping: true);
    } finally {
      _pinging = false;
    }
  }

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

  /// Essay photos: the page's `<input type=file capture>` asks the WebView
  /// for a file; the camera is opened here (screen pinning would block it, so
  /// it is paused meanwhile) and the file handed back. The page itself posts
  /// the photo to `/api/answer-photo`.
  Future<List<String>> _pickPhoto(FileSelectorParams params) async {
    _capturing = true;
    _focusTimer?.cancel();
    _captureTimer?.cancel();
    // The page must not count the camera as leaving the exam either.
    await _js('window.examAppCapture && examAppCapture(true)');
    final wasPinned = await _guard.isLocked();
    try {
      if (wasPinned) await _guard.stopLockTask();
      final path = await (widget.photoPicker ?? _cameraShot)();
      if (path == null) return const [];
      return [Uri.file(path).toString()];
    } catch (_) {
      return const [];
    } finally {
      if (wasPinned && !_disposed) {
        _ignoreFocusUntil = DateTime.now().add(widget.pinSettle);
        await _guard.startLockTask();
      }
      // The app resumes after the camera closes; let that pass first.
      _captureTimer = Timer(const Duration(seconds: 2), () {
        _capturing = false;
        _js('window.examAppCapture && examAppCapture(false)');
      });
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
    if (inMultiWindow && !_capturing) _post('multi_window');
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
    if (_capturing || DateTime.now().isBefore(_ignoreFocusUntil)) return;
    _focusTimer = Timer(const Duration(milliseconds: 1500), () {
      final state = WidgetsBinding.instance.lifecycleState;
      if (_capturing ||
          _left ||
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
    if (_capturing) return;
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

  String? _resultLine(AppLocalizations l, String? reason) => switch (reason) {
    'submitted' => l.kioskDoneSubmitted,
    'timed_out' => l.kioskDoneTimedOut,
    'blocked' => l.kioskDoneBlocked,
    'ended' => l.kioskDoneEnded,
    _ => l.kioskDoneGeneric,
  };

  /// The attempt is final (or the student used the escape): release
  /// everything, say why in a snackbar, and leave. [reason] null = escape.
  Future<void> _finish(String? reason, {bool escape = false}) async {
    if (_exiting || !mounted) return;
    _exiting = true;
    final messenger = ScaffoldMessenger.of(context);
    final line = escape
        ? null
        : _resultLine(AppLocalizations.of(context), reason);
    await _release();
    if (!mounted) return;
    Navigator.of(context).pop();
    if (line != null) messenger.showSnackBar(SnackBar(content: Text(line)));
  }

  /// Back never leaves: only /done or the escape button do.
  void _swallowBack() {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context).kioskCannotExit)),
      );
  }

  Widget _exitButton(AppLocalizations l) => MdButton(
    key: const Key('kiosk-exit'),
    label: l.kioskExit,
    kind: MdButtonKind.secondary,
    onPressed: () => _finish(null, escape: true),
  );

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final web = _web;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _swallowBack();
      },
      child: Scaffold(
        body: SafeArea(
          child: _error
              ? MdEmptyState(
                  title: l.kioskError,
                  action: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      MdButton(
                        key: const Key('kiosk-retry'),
                        label: l.lanRetry,
                        onPressed: _retry,
                      ),
                      if (_hatch) ...[
                        const SizedBox(height: MdSpace.s3),
                        _exitButton(l),
                      ],
                    ],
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
                      if (_hatch) ...[
                        const SizedBox(height: MdSpace.s4),
                        _exitButton(l),
                      ],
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
                    if (_hatch)
                      PositionedDirectional(
                        start: MdSpace.s3,
                        top: MdSpace.s3,
                        child: _exitButton(l),
                      ),
                  ],
                ),
        ),
      ),
    );
  }
}
