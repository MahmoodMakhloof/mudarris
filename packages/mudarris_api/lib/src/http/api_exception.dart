import '../core/redact.dart';

/// An error answer from the API: `{error: {code, message}}` with an HTTP status >= 400.
///
/// [code] is the stable English snake_case code the apps translate. When the body is
/// not that shape (a proxy page, an empty body), [code] is `http_<status>`.
class ApiException implements Exception {
  const ApiException({
    required this.status,
    required this.code,
    required this.message,
    this.details,
  });

  final int status;
  final String code;

  /// The server's English developer text. Never show it to the user: apps translate
  /// [code] (`kErrorMessagesAr` / `errorMessageAr` in `sync/rejection_messages.dart`).
  final String message;

  /// The server's optional `error.details` object (e.g. a plan-limit refusal carries
  /// `{resource, limit, used, upgrade_hint}`); null when absent.
  final Map<String, dynamic>? details;

  /// The tenant hit its plan's student/assistant/group limit (`plan_limit_reached`).
  bool get isPlanLimit => code == 'plan_limit_reached';

  /// The tenant's subscription is suspended: creation is read-only (`subscription_suspended`).
  bool get isSuspended => code == 'subscription_suspended';

  /// `details.resource` of a plan-limit refusal (`student`, `assistant`, ...).
  String? get resource => details?['resource'] as String?;

  /// `details.limit` of a plan-limit refusal; null when absent (or unlimited).
  int? get limit => details?['limit'] as int?;

  /// `details.used` of a plan-limit refusal.
  int? get used => details?['used'] as int?;

  @override
  String toString() => redact('ApiException($status $code): $message');
}

/// The request never got an HTTP answer: no connection, DNS, TLS, reset, or [timeout].
///
/// The outbox treats it like a `5xx`: resend the identical batch later.
class NetworkException implements Exception {
  NetworkException(this.message, {this.isTimeout = false});

  final String message;
  final bool isTimeout;

  @override
  String toString() =>
      redact('NetworkException${isTimeout ? ' (timeout)' : ''}: $message');
}
