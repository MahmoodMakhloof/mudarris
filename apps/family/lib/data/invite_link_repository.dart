import 'package:mudarris_api/mudarris_api.dart';

import 'etag_cache.dart';
import 'keyring_store.dart';

/// Thrown when the invite link can neither be fetched nor read from the cache.
class InviteLinkUnavailable implements Exception {
  const InviteLinkUnavailable();
}

/// The «ادعُ مدرس تاني» share link of one teacher entry. Memory first, then the
/// network; the last good answer is kept in the local `http_cache` table so the
/// button still works offline after the first fetch.
class InviteLinkRepository {
  InviteLinkRepository({
    required FamilyApi api,
    required KeyringStore keyring,
    required EtagCache cache,
    DateTime Function()? clock,
  }) : _api = api,
       _keyring = keyring,
       _cache = cache,
       _clock = clock ?? DateTime.now;

  static const cachePath = '/family/invite-link';

  final FamilyApi _api;
  final KeyringStore _keyring;
  final EtagCache _cache;
  final DateTime Function() _clock;
  final _memory = <String, InviteLink>{};

  Future<InviteLink> get(String entryId) async {
    final hit = _memory[entryId];
    if (hit != null) return hit;
    try {
      final token = await _keyring.token(entryId);
      if (token == null) throw const InviteLinkUnavailable();
      final link = await _api.inviteLink(token);
      _memory[entryId] = link;
      await _cache.write(
        entryId,
        cachePath,
        {'text': link.text, 'url': link.url},
        null,
        _clock().toUtc(),
      );
      return link;
    } on ApiException catch (e) {
      // The server says there is no invite for this teacher: forget any old one.
      if (e.status == 404) await _cache.delete(entryId, cachePath);
      if (e.status == 404) throw const InviteLinkUnavailable();
    } on Object {
      // Offline or any other failure: fall through to the cached copy.
    }
    final row = await _cache.read(entryId, cachePath);
    if (row != null) {
      try {
        final link = InviteLink.fromJson(row.body);
        _memory[entryId] = link;
        return link;
      } on Object {
        // An unreadable row counts as no cache.
      }
    }
    throw const InviteLinkUnavailable();
  }
}
