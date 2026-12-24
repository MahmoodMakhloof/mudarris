import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../features/exam_server/data/submission_sink.dart';
import '../features/exam_server/presentation/exam_server_bloc.dart';
import '../features/exam_server/presentation/live_control_page.dart'
    show clockText;

/// What the exam notification needs from the platform (faked in tests).
abstract interface class ForegroundBackend {
  Future<bool> get isRunning;
  Future<void> start(String title, String text);
  Future<void> update(String title, String text);
  Future<void> stop();
}

const kExamNotificationTitleAr = 'مدرِس: امتحان شغّال';
const _channelId = 'exam_server_live';
const _serviceId = 88401;

/// Top-level entry required by `FlutterForegroundTask.startService`. The task
/// does nothing of its own: the service only keeps the process (and the exam
/// HTTP server in it) alive while the screen is off, with CPU and Wi-Fi locks.
@pragma('vm:entry-point')
void examForegroundTaskStartCallback() {
  FlutterForegroundTask.setTaskHandler(_ExamTaskHandler());
}

class _ExamTaskHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}
}

/// `flutter_foreground_task` v10 on Android. The service type is `dataSync`
/// (matching `android:foregroundServiceType` in the manifest and the
/// `FOREGROUND_SERVICE_DATA_SYNC` permission): the exam server hands exam data
/// to and takes answers from the students' devices. Android 15 caps a dataSync
/// service at 6 hours in 24, longer than any exam.
class FlutterForegroundBackend implements ForegroundBackend {
  bool _inited = false;

  bool get _supported => !kIsWeb && Platform.isAndroid;

  void _init() {
    if (_inited) return;
    _inited = true;
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: _channelId,
        channelName: 'الامتحان المباشر',
        channelDescription: 'بيظهر طول ما سيرفر الامتحان شغّال.',
        onlyAlertOnce: true,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: false,
        playSound: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        allowWakeLock: true,
        allowWifiLock: true,
        autoRunOnBoot: false,
        autoRunOnMyPackageReplaced: false,
      ),
    );
  }

  @override
  Future<bool> get isRunning async =>
      _supported && await FlutterForegroundTask.isRunningService;

  @override
  Future<void> start(String title, String text) async {
    if (!_supported) return;
    _init();
    final perm = await FlutterForegroundTask.checkNotificationPermission();
    if (perm != NotificationPermission.granted) {
      await FlutterForegroundTask.requestNotificationPermission();
    }
    final r = await FlutterForegroundTask.startService(
      serviceId: _serviceId,
      serviceTypes: const [ForegroundServiceTypes.dataSync],
      notificationTitle: title,
      notificationText: text,
      notificationIcon: NotificationIcon(
        metaDataName: 'online.mudarris.EXAM_NOTIFICATION_ICON',
        backgroundColor: mdLight.exam,
      ),
      callback: examForegroundTaskStartCallback,
    );
    if (r is ServiceRequestFailure) throw r.error;
  }

  @override
  Future<void> update(String title, String text) async {
    if (!_supported) return;
    final r = await FlutterForegroundTask.updateService(
      notificationTitle: title,
      notificationText: text,
    );
    if (r is ServiceRequestFailure) throw r.error;
  }

  @override
  Future<void> stop() async {
    if (!_supported) return;
    if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.stopService();
    }
  }
}

/// Keeps an ongoing notification (and so the process) alive while the LAN exam
/// server runs, with the clock and head counts, and stops it when the server
/// stops. A platform failure never touches the exam.
class ExamForegroundCoordinator {
  ExamForegroundCoordinator({
    required ExamServerCubit cubit,
    required ForegroundBackend backend,
    DateTime Function()? now,
    this.minUpdateInterval = const Duration(seconds: 4),
  }) : _cubit = cubit,
       _backend = backend,
       _now = now ?? DateTime.now;

  final ExamServerCubit _cubit;
  final ForegroundBackend _backend;
  final DateTime Function() _now;
  final Duration minUpdateInterval;

  StreamSubscription<ExamServerState>? _sub;
  bool _serviceUp = false;
  String? _lastText;
  DateTime? _lastAt;
  Future<void> _chain = Future<void>.value();

  void start() {
    _sub ??= _cubit.stream.listen(_onState);
    _onState(_cubit.state);
  }

  Future<void> dispose() async {
    await _sub?.cancel();
    _sub = null;
    await _chain;
    if (_serviceUp) await _stop();
  }

  // One platform call at a time, in order.
  void _enqueue(Future<void> Function() job) {
    _chain = _chain.then((_) => job()).catchError((Object _) {});
  }

  void _onState(ExamServerState state) {
    if (state.live) {
      final text = bodyText(state);
      final now = _now();
      if (_serviceUp) {
        if (text == _lastText) return;
        final at = _lastAt;
        if (at != null && now.difference(at) < minUpdateInterval) return;
      }
      _lastText = text;
      _lastAt = now;
      _enqueue(() => _show(text));
    } else if (_serviceUp) {
      _enqueue(_stop);
    }
  }

  Future<void> _show(String text) async {
    try {
      if (!_serviceUp) {
        if (await _backend.isRunning) {
          _serviceUp = true;
          await _backend.update(kExamNotificationTitleAr, text);
        } else {
          await _backend.start(kExamNotificationTitleAr, text);
          _serviceUp = true;
        }
      } else {
        await _backend.update(kExamNotificationTitleAr, text);
      }
    } on Object {
      // Without the service the exam still runs while the app is open.
      _serviceUp = false;
      _lastText = null;
    }
  }

  Future<void> _stop() async {
    _serviceUp = false;
    _lastText = null;
    _lastAt = null;
    try {
      await _backend.stop();
    } on Object {
      // Nothing to do: the service ends with the app.
    }
  }

  /// `الوقت 12:05 · بيحلّوا 3 · سلّموا 1`, plus a pause marker.
  @visibleForTesting
  static String bodyText(ExamServerState s) {
    final submitted = s.sessions.where((e) => e.isSubmitted).length;
    final working = s.sessions
        .where(
          (e) =>
              e.status == SnapshotStatus.inProgress &&
              !e.pendingApproval &&
              !e.isBlocked,
        )
        .length;
    final pause = s.paused ? ' · متوقف مؤقتًا' : '';
    final asks = s.waiting.isEmpty
        ? ''
        : 'مستنيين موافقتك ${s.waiting.length} · ';
    return '$asksالوقت ${clockText(s.remaining)} · بيحلّوا $working · سلّموا $submitted$pause';
  }
}
