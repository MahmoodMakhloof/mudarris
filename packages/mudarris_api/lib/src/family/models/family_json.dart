import '../../feed/feed_json.dart';

export '../../feed/feed_json.dart'
    show
        WireEnum,
        decodeEnum,
        decodeEnumOrNull,
        jsonMap,
        jsonMapOrNull,
        mapList,
        stringList;

/// Throws [FormatException] unless the body's `scope` is [expected]. A family body of the
/// other scope is a stale key (a re-issued code), never a silent mis-decode.
void requireScope(Map<String, dynamic> json, String expected) {
  if (json['scope'] != expected) {
    throw FormatException(
      'Expected a $expected-scope body, got "${json['scope']}"',
    );
  }
}

/// `{status: n}` counts. A status this client does not know is summed under [unknown].
Map<T, int> decodeCounts<T extends WireEnum>(
  List<T> values,
  T unknown,
  Object? raw,
) {
  final out = <T, int>{};
  if (raw == null) return out;
  (raw as Map).forEach((k, v) {
    final e = decodeEnum(values, k, unknown);
    out[e] = (out[e] ?? 0) + (v as num).toInt();
  });
  return out;
}

/// A string-or-null reader that also accepts an absent key.
String? optString(Map<String, dynamic> j, String key) => j[key] as String?;
