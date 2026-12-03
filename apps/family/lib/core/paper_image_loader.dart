import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// A signed storage URL answered `403` (expired or hidden): the caller refetches
/// the exam detail once and tries again.
class PaperImageForbidden implements Exception {
  const PaperImageForbidden();
}

/// Loads one graded-paper photo. An interface so tests never touch the network.
abstract interface class PaperImageLoader {
  /// Throws [PaperImageForbidden] on a storage `403`, any other error otherwise.
  Future<Uint8List> load(String url);
}

/// The production loader: a plain GET of the signed URL (no family token, the
/// signature is the credential, so the token never leaves for storage).
class HttpPaperImageLoader implements PaperImageLoader {
  HttpPaperImageLoader(
    http.Client? client, {
    this.timeout = const Duration(seconds: 20),
  }) : _client = client ?? http.Client();
  final http.Client _client;

  /// A hung storage request ends as a failure (the photo shows its retry).
  final Duration timeout;

  @override
  Future<Uint8List> load(String url) async {
    final r = await _client.get(Uri.parse(url)).timeout(timeout);
    if (r.statusCode == 403) throw const PaperImageForbidden();
    if (r.statusCode != 200) {
      throw StateError('paper image ${r.statusCode}');
    }
    return r.bodyBytes;
  }
}
