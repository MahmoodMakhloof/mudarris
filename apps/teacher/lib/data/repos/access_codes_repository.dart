import 'package:mudarris_api/mudarris_api.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/teacher_copy.dart';

/// What the family-access tab needs (online only, `manage_access_codes`);
/// widget tests fake it.
abstract interface class AccessCodesAccess {
  Future<AccessCodes> codes(String studentId);

  /// Replaces the [scope] code; returns the new one.
  Future<String> rotate(String studentId, AccessScope scope);
  Future<List<FamilyDevice>> devices(String studentId);
  Future<void> revoke(String studentId, String deviceId);
}

/// [AccessCodesAccess] over the REST API.
class AccessCodesRepository implements AccessCodesAccess {
  AccessCodesRepository(this._api);

  final AccessCodesApi _api;

  @override
  Future<AccessCodes> codes(String studentId) => _api.show(studentId);

  @override
  Future<String> rotate(String studentId, AccessScope scope) =>
      _api.rotate(studentId, scope);

  @override
  Future<List<FamilyDevice>> devices(String studentId) =>
      _api.devices(studentId);

  @override
  Future<void> revoke(String studentId, String deviceId) =>
      _api.revokeDevice(studentId, deviceId);
}

/// The wa.me link that shares the [scope] code of [student]: to the parent's
/// number when there is one, else the contact picker (`https://wa.me/?text=`).
Uri whatsAppShareUri(
  StudentRow student,
  AccessCodes codes,
  TeacherCopy copy, {
  AccessScope scope = AccessScope.parent,
}) {
  final label = scope == AccessScope.parent ? 'كود متابعة' : 'كود الطالب';
  final code = scope == AccessScope.parent ? codes.parent : codes.student;
  final text =
      '$label ${student.name} مع ${copy.titleWithName}: $code\n'
      'حمّل تطبيق مدرّس للعائلة وامسح الكود أو اكتبه.';
  final phone = canonicalPhone(student.parentPhone);
  final to = phone == null ? '' : '20${phone.substring(1)}';
  return Uri.parse('https://wa.me/$to?text=${Uri.encodeComponent(text)}');
}

/// Opens WhatsApp with the code message; false when nothing could open it.
Future<bool> shareCodesViaWhatsApp(
  StudentRow student,
  AccessCodes codes,
  TeacherCopy copy, {
  AccessScope scope = AccessScope.parent,
  Future<bool> Function(Uri uri)? launch,
}) {
  final uri = whatsAppShareUri(student, codes, copy, scope: scope);
  return (launch ?? _launchExternal)(uri);
}

Future<bool> _launchExternal(Uri uri) =>
    launchUrl(uri, mode: LaunchMode.externalApplication);
