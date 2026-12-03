import 'package:flutter/services.dart';

/// The native protections of the exam kiosk (see MainActivity.kt): screenshot
/// blocking, screen pinning, Wi-Fi binding, and reports of split-screen and
/// lost focus.
class ExamGuard {
  ExamGuard({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName) {
    _channel.setMethodCallHandler(_onCall);
  }

  static const channelName = 'online.mudarris.family/exam_guard';

  final MethodChannel _channel;

  /// Split-screen or a pop-up window opened over the exam (true), or closed
  /// again (false).
  void Function(bool inMultiWindow)? onMultiWindow;

  /// The exam lost focus (notification shade, a floating app) or got it back.
  void Function(bool hasFocus)? onFocus;

  /// Stops listening to the platform (the kiosk is closed).
  void dispose() {
    _channel.setMethodCallHandler(null);
    onMultiWindow = null;
    onFocus = null;
  }

  Future<void> _onCall(MethodCall call) async {
    switch (call.method) {
      case 'multiWindow':
        onMultiWindow?.call(call.arguments == true);
      case 'focus':
        onFocus?.call(call.arguments == true);
    }
  }

  Future<bool> _bool(String method) async {
    try {
      return await _channel.invokeMethod<bool>(method) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// FLAG_SECURE on: only while the kiosk is open.
  Future<bool> secureOn() => _bool('secureOn');
  Future<bool> secureOff() => _bool('secureOff');
  Future<bool> startLockTask() => _bool('startLockTask');
  Future<bool> stopLockTask() => _bool('stopLockTask');
  Future<bool> isLocked() => _bool('isLocked');
  Future<bool> isInMultiWindow() => _bool('isInMultiWindow');

  /// Binds the process to the hotspot's Wi-Fi (it has no internet), and keeps
  /// it bound when the network drops and comes back.
  Future<bool> bindToWifi() => _bool('bindToWifi');

  /// Releases the binding after the exam (P4-5): the rest of the app needs the
  /// normal network again.
  Future<bool> unbindWifi() => _bool('unbindWifi');
}
