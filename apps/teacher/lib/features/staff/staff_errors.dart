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

/// Shown under a refused create (409): the email may already belong to an account.
const kStaffExistsHintAr =
    'ممكن يكون الحساب موجود بالفعل. دوّر عليه في قائمة الموظفين وغيّر كلمة المرور من هناك.';

/// Whether a failed staff create hints that the account already exists.
bool staffCreateConflict(Object e) => e is ApiException && e.status == 409;
