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
  });

  final int status;
  final String code;

  /// The server's English developer text. Never show it to the user: apps translate
  /// [code] (`kErrorMessagesAr` / `errorMessageAr` in `sync/rejection_messages.dart`).
  final String message;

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
