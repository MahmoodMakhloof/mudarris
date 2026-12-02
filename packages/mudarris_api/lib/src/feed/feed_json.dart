import '../core/marks.dart';
import '../core/money.dart';

/// An enum with a stable wire string and an `unknown` member for values a newer
/// server may send. Decoding never throws on a new value.
abstract interface class WireEnum {
  String get wire;
}

/// [raw] decoded against [values]; [unknown] for any other string (or a non-string).
T decodeEnum<T extends WireEnum>(List<T> values, Object? raw, T unknown) {
  for (final v in values) {
    if (v != unknown && v.wire == raw) return v;
  }
  return unknown;
}

/// Like [decodeEnum], but `null` stays `null`.
T? decodeEnumOrNull<T extends WireEnum>(
  List<T> values,
  Object? raw,
  T unknown,
) => raw == null ? null : decodeEnum(values, raw, unknown);

/// The common surface of every typed feed view.
abstract class FeedRow {
  /// The feed entity's id (`Change.id`).
  String get id;

  /// The original `data` map, untouched (stored as-is by the local DB).
  Map<String, dynamic> get raw;

  /// The decoded enum fields by wire key (diagnostics and tests).
  Map<String, Enum?> get enumFields => const {};
}

// Strict-cast friendly readers. A wrong type throws a TypeError / FormatException:
// the feed is the server's own view, so a shape error is a real bug.

Money money(Object? v) => Money.parse(v as String);
Money? moneyOrNull(Object? v) => v == null ? null : Money.parse(v as String);
Marks marks(Object? v) => Marks.parse(v as String);
Marks? marksOrNull(Object? v) => v == null ? null : Marks.parse(v as String);

List<String> stringList(Object? v) => [
  for (final x in (v as List? ?? const [])) x as String,
];
List<String>? stringListOrNull(Object? v) => v == null ? null : stringList(v);
List<int>? intListOrNull(Object? v) =>
    v == null ? null : [for (final x in v as List) x as int];

Map<String, dynamic> jsonMap(Object? v) => (v as Map).cast<String, dynamic>();
Map<String, dynamic>? jsonMapOrNull(Object? v) => v == null ? null : jsonMap(v);

List<T> mapList<T>(Object? v, T Function(Map<String, dynamic>) f) => [
  for (final x in (v as List? ?? const [])) f(jsonMap(x)),
];
