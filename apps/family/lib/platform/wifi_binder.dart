import 'package:flutter/services.dart';

import 'exam_guard.dart';

/// Binds the process to the hotspot's Wi-Fi (it has no internet, so Android
/// would otherwise send LAN traffic over mobile data). An interface so the
/// connect cubit can be tested without a platform.
abstract interface class WifiBinder {
  /// Best effort: false when there is no Wi-Fi or no platform.
  Future<bool> bind();

  /// Releases the binding. Safe to call when nothing is bound.
  Future<bool> unbind();

  /// Opens the phone's own list of networks, so the student joins the teacher's
  /// without going to look for the settings.
  Future<bool> openNetworks();
}

/// The Android implementation over the exam-guard channel. It only invokes
/// methods: it never installs the channel's handler, which belongs to the
/// kiosk's own [ExamGuard] while an exam is open.
class ChannelWifiBinder implements WifiBinder {
  ChannelWifiBinder({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(ExamGuard.channelName);
  final MethodChannel _channel;

  Future<bool> _call(String method) async {
    try {
      return await _channel.invokeMethod<bool>(method) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<bool> bind() => _call('bindToWifi');
  @override
  Future<bool> unbind() => _call('unbindWifi');
  @override
  Future<bool> openNetworks() => _call('openWifi');
}
