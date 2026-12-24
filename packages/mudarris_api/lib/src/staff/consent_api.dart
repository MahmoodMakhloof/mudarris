import '../core/consent.dart';
import '../http/api_client.dart';

/// One student's consent, for the teacher. While [asked] is false nobody is asked anywhere: show nothing about it.
class StudentConsent {
  StudentConsent.fromJson(Map<String, dynamic> j)
    : asked = j['asked'] as bool,
      state = ConsentState.fromJson(j);

  final bool asked;
  final ConsentState state;
}

/// The active students whose guardian has not agreed.
class MissingConsents {
  MissingConsents.fromJson(Map<String, dynamic> j)
    : asked = j['asked'] as bool,
      total = j['total'] as int,
      studentIds = {for (final id in j['missing'] as List) id as String};

  final bool asked;

  /// All active students.
  final int total;
  final Set<String> studentIds;
}

/// The guardian's consent from the teacher's side (docs/SYNC_PROTOCOL.md, "Guardian's consent").
class ConsentApi {
  ConsentApi(this._api);

  final ApiClient _api;

  Future<StudentConsent> show(String studentId) async {
    final r = await _api.send('GET', '/students/$studentId/consent');
    return StudentConsent.fromJson(r.jsonMap);
  }

  /// The teacher holds a signed paper ([given]), or was asked to take a consent back. Needs `edit_students`.
  Future<StudentConsent> record(
    String studentId, {
    required bool given,
    String? guardianName,
  }) async {
    final r = await _api.send(
      'POST',
      '/students/$studentId/consent',
      json: {
        'decision': given
            ? ConsentStatus.given.wire
            : ConsentStatus.withdrawn.wire,
        'guardianName': ?guardianName,
      },
    );
    return StudentConsent.fromJson(r.jsonMap);
  }

  Future<MissingConsents> missing() async {
    final r = await _api.send('GET', '/consents/missing');
    return MissingConsents.fromJson(r.jsonMap);
  }
}
