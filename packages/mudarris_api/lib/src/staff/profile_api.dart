import '../feed/teacher_links.dart';
import '../feed/teacher_profiles.dart';
import '../http/api_client.dart';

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
}
