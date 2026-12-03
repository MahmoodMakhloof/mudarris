import 'package:mudarris_api/mudarris_api.dart';

const kStaffOfflineAr = 'يتطلب اتصالاً بالإنترنت';

/// An Arabic line for a failed staff call: offline, the server's refusal translated
/// by code (never its English text), or the generic line.
String staffErrorAr(Object e) => switch (e) {
  NetworkException() => kStaffOfflineAr,
  ApiException(status: 0) => kStaffOfflineAr,
  ApiException(:final code) => errorMessageAr(code),
  _ => kGenericErrorAr,
};

/// Shown under a refused create (409 `email_taken`). The email is unique across all
/// tenants and the server has no owner-side password reset, so the only ways out are
/// another email or the account owner's own "forgot password".
const kStaffExistsHintAr =
    'هذا البريد مسجّل بالفعل. استخدم بريدًا آخر، أو اطلب من صاحب الحساب يضغط «نسيت كلمة المرور» في شاشة الدخول.';

/// Whether a failed staff create hints that the account already exists.
bool staffCreateConflict(Object e) => e is ApiException && e.status == 409;
