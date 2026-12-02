import 'dart:convert';

/// Deterministic JSON mirroring `apps/api/src/common/canonical-json.ts`:
/// object keys sorted recursively by UTF-16 code unit, array order kept, nulls kept.
String canonicalJson(Object? value) => jsonEncode(_sort(value));

Object? _sort(Object? v) {
  if (v is List) return v.map(_sort).toList();
  if (v is Map) {
    final keys = v.keys.map((k) => k.toString()).toList()..sort();
    return {for (final k in keys) k: _sort(v[k])};
  }
  return v;
}
