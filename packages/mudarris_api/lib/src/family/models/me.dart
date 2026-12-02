import 'family_json.dart';

enum FamilyScope implements WireEnum {
  parent('parent'),
  student('student'),
  unknown('');

  const FamilyScope(this.wire);
  @override
  final String wire;

  static FamilyScope decode(Object? raw) =>
      decodeEnum(values, raw, FamilyScope.unknown);
}

class FamilyStudentRef {
  FamilyStudentRef.fromJson(Map<String, dynamic> j)
    : id = j['id'] as String,
      name = j['name'] as String;
  final String id;
  final String name;
}

class FamilyTenantRef {
  FamilyTenantRef.fromJson(Map<String, dynamic> j)
    : id = j['id'] as String,
      displayName = j['displayName'] as String;
  final String id;
  final String displayName;
}

/// `GET /family/me`.
class FamilyMe {
  FamilyMe.fromJson(Map<String, dynamic> j)
    : scope = FamilyScope.decode(j['scope']),
      student = FamilyStudentRef.fromJson(jsonMap(j['student'])),
      tenant = FamilyTenantRef.fromJson(jsonMap(j['tenant']));

  final FamilyScope scope;
  final FamilyStudentRef student;
  final FamilyTenantRef tenant;
}

/// `POST /family/redeem`: what `/family/me` returns plus the once-only [deviceToken].
///
/// Deliberately has no `toString`-style dump of the token.
class RedeemResult {
  RedeemResult.fromJson(Map<String, dynamic> j)
    : scope = FamilyScope.decode(j['scope']),
      student = FamilyStudentRef.fromJson(jsonMap(j['student'])),
      tenant = FamilyTenantRef.fromJson(jsonMap(j['tenant'])),
      deviceToken = j['deviceToken'] as String;

  final FamilyScope scope;
  final FamilyStudentRef student;
  final FamilyTenantRef tenant;
  final String deviceToken;
}
