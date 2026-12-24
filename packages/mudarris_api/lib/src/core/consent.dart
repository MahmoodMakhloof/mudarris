import '../feed/feed_json.dart';

/// Where a student stands with the guardian's consent. `none` also when the consent was to a text that no longer counts.
enum ConsentStatus implements WireEnum {
  none('none'),
  given('given'),
  withdrawn('withdrawn'),

  /// A value this build does not know.
  unknown('');

  const ConsentStatus(this.wire);

  @override
  final String wire;
}

/// How the consent came: the form on the teacher's page, the link in a message, the family app, or a signed paper.
enum ConsentSource implements WireEnum {
  registration('registration'),
  link('link'),
  familyApp('family_app'),
  paper('paper'),
  unknown('');

  const ConsentSource(this.wire);

  @override
  final String wire;
}

/// The last word on one student, as every consent route answers it.
class ConsentState {
  ConsentState.fromJson(Map<String, dynamic> j)
    : status = decodeEnum(
        ConsentStatus.values,
        j['status'],
        ConsentStatus.unknown,
      ),
      at = j['at'] as String?,
      source = decodeEnumOrNull(
        ConsentSource.values,
        j['source'],
        ConsentSource.unknown,
      ),
      guardianName = j['guardianName'] as String?;

  final ConsentStatus status;

  /// UTC ISO 8601.
  final String? at;
  final ConsentSource? source;
  final String? guardianName;
}

/// What a guardian is asked: the text he reads, and what he has said about it.
class ConsentAsk {
  ConsentAsk.fromJson(Map<String, dynamic> j)
    : version = j['version'] as int,
      text = j['text'] as String,
      state = ConsentState.fromJson(j);

  final int version;

  /// Paragraphs, separated by newlines.
  final String text;
  final ConsentState state;
}
