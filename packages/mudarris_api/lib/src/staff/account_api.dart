import 'dart:typed_data';

import '../http/api_client.dart';

/// What a teacher may ask about his own data (docs/RUNBOOK.md, "Erasing and copies of the data").
class AccountApi {
  AccountApi(this._api);

  final ApiClient _api;

  /// Everything he keeps here as one Excel file. Needs `manage_backup`. Long to make and to fetch on a slow line.
  Future<Uint8List> export() async {
    final r = await _api.send(
      'GET',
      '/account/export',
      timeout: const Duration(minutes: 3),
    );
    return r.bodyBytes;
  }

  /// When he asked for his account to be erased, or null. The owner only, like the two below.
  Future<DateTime?> erasureRequestedAt() async =>
      _at(await _api.send('GET', '/account/erasure'));

  /// Asks for it. Nothing goes until whoever runs the platform does it. `400 wrong_password`.
  Future<DateTime?> requestErasure(String password) async => _at(
    await _api.send('POST', '/account/erasure', json: {'password': password}),
  );

  /// Changed his mind.
  Future<void> withdrawErasure() async {
    await _api.send('DELETE', '/account/erasure');
  }

  static DateTime? _at(ApiResponse r) {
    final at = r.jsonMap['requestedAt'] as String?;
    return at == null ? null : DateTime.parse(at);
  }
}
