import 'package:mudarris_api/mudarris_api.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/env.dart';
import '../../core/teacher_copy.dart';

/// What the family-access tab and the rounds of messages need (online only, `manage_access_codes`): the codes, the devices and
/// the guardian's consent; widget tests fake it.
abstract interface class AccessCodesAccess {
  Future<AccessCodes> codes(String studentId);

  /// Replaces the [scope] code; returns the new one.
  Future<String> rotate(String studentId, AccessScope scope);
  Future<List<FamilyDevice>> devices(String studentId);
  Future<void> revoke(String studentId, String deviceId);

  /// Where the guardian stands. While `asked` is false nobody is asked anywhere: show nothing about it.
  Future<StudentConsent> consent(String studentId);

  /// The teacher holds a signed paper ([given]), or was asked to take a consent back (`edit_students`).
  Future<StudentConsent> recordConsent(
    String studentId, {
    required bool given,
    String? guardianName,
  });
  Future<MissingConsents> missingConsents();
}

/// [AccessCodesAccess] over the REST API.
class AccessCodesRepository implements AccessCodesAccess {
  AccessCodesRepository(this._api, this._consents);

  final AccessCodesApi _api;
  final ConsentApi _consents;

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

  @override
  Future<StudentConsent> consent(String studentId) => _consents.show(studentId);

  @override
  Future<StudentConsent> recordConsent(
    String studentId, {
    required bool given,
    String? guardianName,
  }) => _consents.record(studentId, given: given, guardianName: guardianName);

  @override
  Future<MissingConsents> missingConsents() => _consents.missing();
}

/// The page a parent opens before he has the app: whose code it is, the consent when it is asked for, and the app itself. The
/// code stays behind the `#`, so it is in no log.
String familyLink(String code) => '${Env.webBaseUrl}/parent#$code';

/// The sheet a guardian signs by hand, ready to print.
Uri get consentPaperUri => Uri.parse('${Env.webBaseUrl}/consent');

/// The wa.me link that shares the [scope] code of [student]: to the parent's
/// number when there is one, else the contact picker (`https://wa.me/?text=`).
/// [forConsent] when the guardian's yes is what the teacher is after.
Uri whatsAppShareUri(
  StudentRow student,
  AccessCodes codes,
  TeacherCopy copy, {
  AccessScope scope = AccessScope.parent,
  bool forConsent = false,
}) {
  final label = scope == AccessScope.parent ? 'كود متابعة' : 'كود الطالب';
  final code = scope == AccessScope.parent ? codes.parent : codes.student;
  final text = forConsent
      ? 'محتاجين موافقة ولي الأمر على تسجيل بيانات ${student.name} مع ${copy.titleWithName}.\n'
            'افتح اللينك، اقرا ووافق، وهتلاقي فيه تطبيق المتابعة:\n${familyLink(codes.parent)}'
      : '$label ${student.name} مع ${copy.titleWithName}: $code\n'
            'افتح اللينك ده، وهتلاقي التطبيق وخطواته:\n${familyLink(code)}';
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
  bool forConsent = false,
  Future<bool> Function(Uri uri)? launch,
}) {
  final uri = whatsAppShareUri(
    student,
    codes,
    copy,
    scope: scope,
    forConsent: forConsent,
  );
  return (launch ?? _launchExternal)(uri);
}

Future<bool> _launchExternal(Uri uri) =>
    launchUrl(uri, mode: LaunchMode.externalApplication);
