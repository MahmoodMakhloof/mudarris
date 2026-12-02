import 'family_json.dart';

enum FamilyHonorific implements WireEnum {
  mister('mister'),
  ustaz('ustaz'),
  miss('miss'),
  ustaza('ustaza'),
  unknown('');

  const FamilyHonorific(this.wire);
  @override
  final String wire;
}

enum FamilyTeacherGender implements WireEnum {
  male('male'),
  female('female'),
  unknown('');

  const FamilyTeacherGender(this.wire);
  @override
  final String wire;
}

enum FamilyLinkPlatform implements WireEnum {
  website('website'),
  youtube('youtube'),
  facebook('facebook'),
  tiktok('tiktok'),
  instagram('instagram'),
  telegram('telegram'),
  x('x'),
  whatsapp('whatsapp'),
  unknown('');

  const FamilyLinkPlatform(this.wire);
  @override
  final String wire;
}

class TeacherLink {
  TeacherLink.fromJson(Map<String, dynamic> j)
    : platform = decodeEnum(
        FamilyLinkPlatform.values,
        j['platform'],
        FamilyLinkPlatform.unknown,
      ),
      platformRaw = j['platform'] as String? ?? '',
      url = j['url'] as String;
  final FamilyLinkPlatform platform;
  final String platformRaw;
  final String url;
}

class TeacherBranding {
  TeacherBranding.fromJson(Map<String, dynamic>? j)
    : logoUrl = j?['logoUrl'] as String?,
      accentColor = j?['accentColor'] as String?;
  final String? logoUrl;
  final String? accentColor;
}

/// `GET /family/teacher` and `home.teacher`.
class TeacherBrand {
  TeacherBrand.fromJson(Map<String, dynamic> j)
    : tenantId = j['tenantId'] as String,
      slug = j['slug'] as String?,
      displayName = j['displayName'] as String,
      honorific = decodeEnum(
        FamilyHonorific.values,
        j['honorific'],
        FamilyHonorific.unknown,
      ),
      gender = decodeEnum(
        FamilyTeacherGender.values,
        j['gender'],
        FamilyTeacherGender.unknown,
      ),
      subjects = stringList(j['subjects']),
      gradesTaught = stringList(j['gradesTaught']),
      slogan = j['slogan'] as String?,
      bio = j['bio'] as String?,
      contactPhone = j['contactPhone'] as String?,
      links = mapList(j['links'], TeacherLink.fromJson),
      branding = TeacherBranding.fromJson(jsonMapOrNull(j['branding'])),
      timezone = j['timezone'] as String? ?? 'Africa/Cairo';

  final String tenantId;
  final String? slug;
  final String displayName;
  final FamilyHonorific honorific;
  final FamilyTeacherGender gender;
  final List<String> subjects;
  final List<String> gradesTaught;
  final String? slogan;
  final String? bio;
  final String? contactPhone;
  final List<TeacherLink> links;
  final TeacherBranding branding;
  final String timezone;
}
