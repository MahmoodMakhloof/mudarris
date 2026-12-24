import 'dart:typed_data';

import '../feed/teacher_links.dart';
import '../feed/teacher_profiles.dart';
import '../http/api_client.dart';
import '../http/api_exception.dart';

/// `GET /profile`: the feed's profile view (without `id`), the public slug and the links.
class ProfileInfo {
  ProfileInfo.fromJson(Map<String, dynamic> json)
    : profile = TeacherProfileRow.fromJson(json),
      slug = json['slug'] as String?,
      links = [
        for (final l in json['links'] as List? ?? const [])
          TeacherLinkRow.fromJson((l as Map).cast<String, dynamic>()),
      ];

  final TeacherProfileRow profile;

  /// The public page address (`mudarris.online/<slug>`), or null when unset.
  final String? slug;
  final List<TeacherLinkRow> links;
}

/// The pictures of the teacher's page (the logo is in the family app too).
enum PageMedia { logo, cover }

/// `/profile`. Profile edits are `profile.patch` commands, never REST.
class ProfileApi {
  ProfileApi(this._api);

  final ApiClient _api;

  Future<ProfileInfo> get() async {
    final r = await _api.send('GET', '/profile');
    return ProfileInfo.fromJson(r.jsonMap);
  }

  /// `PUT /profile/slug` (`manage_settings`). `409 slug_taken`; `400 validation_failed`
  /// for a reserved or malformed slug (3-32 of `[a-z0-9-]`, no edge hyphen).
  Future<String> setSlug(String slug) async {
    final r = await _api.send('PUT', '/profile/slug', json: {'slug': slug});
    return r.jsonMap['slug'] as String;
  }

  /// `POST /profile/media/:kind` (`manage_settings`): the picture as it is, PNG, JPEG or WebP. Gives back its version, the
  /// one the feed carries next. `415 unsupported_media`; `400 validation_failed` when it is too big or too small.
  Future<String> uploadMedia(
    PageMedia kind,
    List<int> bytes,
    String contentType,
  ) async {
    final r = await _api.send(
      'POST',
      '/profile/media/${kind.name}',
      raw: RawBody(bytes, contentType),
      timeout: const Duration(seconds: 60),
    );
    return r.jsonMap['version'] as String;
  }

  /// `GET /public/t/:slug/media/:kind`: the picture everybody sees; null when there is none.
  Future<Uint8List?> publicMedia(
    String slug,
    PageMedia kind,
    String version,
  ) async {
    try {
      final r = await _api.send(
        'GET',
        '/public/t/$slug/media/${kind.name}',
        query: {'v': version},
        auth: AuthMode.none,
      );
      return r.bodyBytes;
    } on ApiException catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }

  /// `DELETE /profile/media/:kind` (`manage_settings`). One that is not there is already gone.
  Future<void> removeMedia(PageMedia kind) async {
    try {
      await _api.send('DELETE', '/profile/media/${kind.name}');
    } on ApiException catch (e) {
      if (e.status != 404) rethrow;
    }
  }
}
