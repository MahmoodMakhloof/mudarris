import 'dart:convert';

/// Deterministic JSON mirroring `apps/api/src/common/canonical-json.ts`:
/// object keys sorted recursively by UTF-16 code unit, array order kept, nulls kept.
///
/// Matches the API for ints, strings, bools, nulls, lists and maps. Integral finite
/// doubles are encoded as ints (as JS does: `1.0` -> `1`). Non-integral doubles may
/// differ in exponent format.
String canonicalJson(Object? value) => jsonEncode(_sort(value));

Object? _sort(Object? v) {
  if (v is List) return v.map(_sort).toList();
  if (v is Map) {
    final keys = v.keys.map((k) => k.toString()).toList()..sort();
    return {for (final k in keys) k: _sort(v[k])};
  }
  if (v is double && v.isFinite && v == v.truncateToDouble()) return v.toInt();
  return v;
}
