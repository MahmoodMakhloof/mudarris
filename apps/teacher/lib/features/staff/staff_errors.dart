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
