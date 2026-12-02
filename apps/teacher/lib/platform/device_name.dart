import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';

/// `"<manufacturer> <model>"` (e.g. `samsung SM-A515F`), sent at login so the
/// owner can tell sessions apart. `null` when the platform does not answer; the
/// login then goes without a device name. Android only (the build is Android only).
Future<String?> androidDeviceName([DeviceInfoPlugin? plugin]) async {
  if (defaultTargetPlatform != TargetPlatform.android) return null;
  try {
    final info = await (plugin ?? DeviceInfoPlugin()).androidInfo;
    return formatDeviceName(info.manufacturer, info.model);
  } catch (_) {
    return null;
  }
}

/// Joins the two parts, trimmed, capped at 100 characters; `null` when both are empty.
String? formatDeviceName(String manufacturer, String model) {
  final s = '${manufacturer.trim()} ${model.trim()}'.trim();
  if (s.isEmpty) return null;
  return s.length > 100 ? s.substring(0, 100) : s;
}
