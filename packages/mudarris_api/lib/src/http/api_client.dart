import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'api_exception.dart';
import 'token_provider.dart';

/// Which `Authorization` header a request carries.
enum AuthMode {
  /// No header (login, refresh, logout, password reset, public routes).
  none,

  /// `Bearer <access>`; a `401 unauthorized` refreshes once and retries once.
  ///
  /// Family routes use [none] plus an explicit `Authorization: Family <token>` header
  /// (the token is chosen per call) and are never refreshed.
  staff,
}

/// A successful (status < 400) answer. `204` and `304` have an empty body.
class ApiResponse {
  ApiResponse(this.status, this.headers, this.bodyBytes);

  final int status;

  /// Lower-cased header names, as `package:http` gives them.
  final Map<String, String> headers;
  final Uint8List bodyBytes;

  /// The decoded JSON body, or `null` for an empty body.
  ///
  /// A malformed body throws `FormatException('Invalid JSON body')` with no source
  /// attached, so a truncated login or refresh answer never carries its tokens into
  /// an error message or a log.
  late final Object? json = _decode(bodyBytes);

  static Object? _decode(Uint8List bytes) {
    if (bytes.isEmpty) return null;
    try {
      return jsonDecode(utf8.decode(bytes));
    } on FormatException {
      throw const FormatException('Invalid JSON body');
    }
  }

  /// [json] as an object; throws [FormatException] for anything else.
  Map<String, Object?> get jsonMap {
    final j = json;
    if (j is Map<String, Object?>) return j;
    throw FormatException('Expected a JSON object, got ${j.runtimeType}');
  }
}

/// A request body that is not JSON.
class RawBody {
  const RawBody(this.bytes, this.contentType);

  final List<int> bytes;
  final String contentType;
}

/// The HTTP core shared by every REST and sync client.
///
/// [baseUrl] may carry a path prefix (`https://mudarris.online/api`, ruling X1): a
/// request path is appended to the base path, never resolved against it.
class ApiClient {
  ApiClient({
    required Uri baseUrl,
    required http.Client http,
    TokenProvider? tokens,
    Duration timeout = const Duration(seconds: 20),
  }) : _base = baseUrl,
       _http = http,
       _tokens = tokens,
       _timeout = timeout;

  final Uri _base;

  /// The base URL this client appends request paths to.
  Uri get baseUrl => _base;
  final http.Client _http;
  final TokenProvider? _tokens;
  final Duration _timeout;

  /// One refresh shared by every request that hit a `401` meanwhile.
  Future<String?>? _refreshing;

  /// The full URL for [path] (raw, unencoded segments; no query string) and [query].
  Uri urlFor(String path, [Map<String, String>? query]) {
    if (path.contains('?') || path.contains('#')) {
      throw ArgumentError.value(
        path,
        'path',
        'pass query parameters through `query`',
      );
    }
    final segments = [
      ..._base.pathSegments.where((s) => s.isNotEmpty),
      ...path.split('/').where((s) => s.isNotEmpty),
    ];
    return Uri(
      scheme: _base.scheme,
      userInfo: _base.userInfo.isEmpty ? null : _base.userInfo,
      host: _base.host,
      port: _base.hasPort ? _base.port : null,
      pathSegments: segments,
      queryParameters: (query == null || query.isEmpty) ? null : query,
    );
  }

  /// Sends one request. Throws [ApiException] for status >= 400 and
  /// [NetworkException] when no answer arrives within the timeout.
  ///
  /// With [AuthMode.staff], a `401` whose code is `unauthorized` (or not JSON) is
  /// retried once, identically, with a fresh access token: either one another request
  /// already obtained, or one from a single shared [TokenProvider.refreshAfter401].
  /// Business `401`s (`invalid_token`, `invalid_credentials`, `token_reused`) are
  /// never retried.
  ///
  /// [jsonBuilder] (exclusive with [json]) is called and encoded on every attempt,
  /// for a body that must change after a refresh (change-password carries the
  /// refresh token, which the refresh has just rotated).
  ///
  /// [raw] (exclusive with both) goes out as it is, under its own content type: a picture.
  ///
  /// [timeout] replaces the client's own for an answer that is long to make.
  Future<ApiResponse> send(
    String method,
    String path, {
    Object? json,
    FutureOr<Object?> Function()? jsonBuilder,
    RawBody? raw,
    Map<String, String>? query,
    Map<String, String>? headers,
    AuthMode auth = AuthMode.staff,
    Duration? timeout,
  }) async {
    final wait = timeout ?? _timeout;
    final url = urlFor(path, query);
    if ([json, jsonBuilder, raw].nonNulls.length > 1) {
      throw ArgumentError('pass one of json, jsonBuilder and raw');
    }
    final fixed =
        raw?.bytes ?? (json == null ? null : utf8.encode(jsonEncode(json)));
    final type = raw?.contentType ?? 'application/json; charset=utf-8';
    Future<List<int>?> body() async {
      if (jsonBuilder == null) return fixed;
      final j = await jsonBuilder();
      return j == null ? null : utf8.encode(jsonEncode(j));
    }

    final tokens = _tokens;
    if (auth != AuthMode.none && tokens == null) {
      throw StateError('AuthMode.$auth needs a TokenProvider');
    }

    final token = auth == AuthMode.none ? null : await tokens!.accessToken();
    final first = await _once(
      method,
      url,
      await body(),
      type,
      headers,
      auth,
      token,
      wait,
    );
    if (first.statusCode != 401 ||
        auth != AuthMode.staff ||
        !_isAccessFailure(first)) {
      return _finish(first);
    }

    final current = await tokens!.accessToken();
    final String? next;
    if (current != null && current != token) {
      next = current; // Already replaced while this request was in flight.
    } else {
      next = await _refreshOnce(tokens);
    }
    if (next == null) return _finish(first);
    return _finish(
      await _once(method, url, await body(), type, headers, auth, next, wait),
    );
  }

  Future<String?> _refreshOnce(TokenProvider tokens) {
    final inflight = _refreshing;
    if (inflight != null) return inflight;
    final f = tokens.refreshAfter401().whenComplete(() => _refreshing = null);
    _refreshing = f;
    return f;
  }

  static bool _isAccessFailure(http.Response r) {
    final code = _errorBody(r)?.$1;
    return code == null || code == 'unauthorized';
  }

  Future<http.Response> _once(
    String method,
    Uri url,
    List<int>? body,
    String contentType,
    Map<String, String>? extra,
    AuthMode auth,
    String? token,
    Duration wait,
  ) async {
    final req = http.Request(method, url);
    req.headers['accept'] = 'application/json';
    if (extra != null) req.headers.addAll(extra);
    if (token != null) {
      req.headers['authorization'] = 'Bearer $token';
    }
    if (body != null) {
      req.headers['content-type'] = contentType;
      req.bodyBytes = body;
    }
    try {
      final streamed = await _http.send(req).timeout(wait);
      return await http.Response.fromStream(streamed).timeout(wait);
    } on TimeoutException {
      throw NetworkException(
        '$method ${url.path} timed out after ${wait.inSeconds}s',
        isTimeout: true,
      );
    } on ApiException {
      rethrow;
    } on Exception catch (e) {
      throw NetworkException('$method ${url.path} failed: $e');
    }
  }

  static ApiResponse _finish(http.Response r) {
    if (r.statusCode < 400) {
      return ApiResponse(r.statusCode, r.headers, r.bodyBytes);
    }
    final parsed = _errorBody(r);
    if (parsed != null) {
      throw ApiException(
        status: r.statusCode,
        code: parsed.$1,
        message: parsed.$2,
        details: parsed.$3,
      );
    }
    throw ApiException(
      status: r.statusCode,
      code: 'http_${r.statusCode}',
      message: 'HTTP ${r.statusCode}',
    );
  }

  /// `(code, message, details)` from `{error: {code, message, details?}}`, or `null` for any other body.
  static (String, String, Map<String, dynamic>?)? _errorBody(http.Response r) {
    try {
      final j = jsonDecode(utf8.decode(r.bodyBytes));
      if (j is Map && j['error'] is Map) {
        final e = j['error'] as Map;
        final code = e['code'];
        if (code is String && code.isNotEmpty) {
          final message = e['message'];
          final details = e['details'];
          return (
            code,
            message is String ? message : code,
            details is Map ? details.cast<String, dynamic>() : null,
          );
        }
      }
    } on FormatException {
      // Not JSON (or not UTF-8): fall through.
    }
    return null;
  }
}
