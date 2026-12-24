import 'package:mudarris_api/mudarris_api.dart';

/// Client-side checks that mirror the strict `profile.patch` schema
/// (`apps/api/src/settings/profile.commands.ts`), so an invalid value never reaches
/// the outbox (and never shows optimistically).

const kNeedStartAndEnd = 'اختار بداية ونهاية مختلفين';

/// Arabic labels of the four honorifics, in display order. The honorific also
/// fixes the gender (server rule: `mister`/`ustaz` are male, the others female).
const List<Honorific> kHonorifics = [
  Honorific.mister,
  Honorific.ustaz,
  Honorific.miss,
  Honorific.ustaza,
];

String honorificLabel(Honorific h) => switch (h) {
  Honorific.mister => 'مستر',
  Honorific.ustaz || Honorific.unknown => 'أستاذ',
  Honorific.miss => 'مس',
  Honorific.ustaza => 'أستاذة',
};

Gender genderOf(Honorific h) =>
    h == Honorific.mister || h == Honorific.ustaz || h == Honorific.unknown
    ? Gender.male
    : Gender.female;

/// Whether [h] and [g] agree.
bool honorificMatchesGender(Honorific h, Gender g) => genderOf(h) == g;

String? validateDisplayName(String v) {
  final t = v.trim();
  if (t.isEmpty) return 'اكتب الاسم';
  if (t.length > 200) return 'الاسم طويل (الحد 200 حرف)';
  return null;
}

String? validateSlogan(String v) =>
    v.trim().length > 200 ? 'الجملة طويلة (الحد 200 حرف)' : null;

String? validateBio(String v) =>
    v.trim().length > 2000 ? 'النبذة طويلة (الحد 2000 حرف)' : null;

/// Empty means "no phone". Otherwise an Egyptian mobile.
String? validateContactPhone(String v) {
  final t = v.trim();
  if (t.isEmpty) return null;
  return canonicalPhone(t) == null ? 'ده مش رقم موبايل مصري' : null;
}

/// Both null (cleared) or both set and different.
String? validateQuietHours(int? start, int? end) {
  if (start == null && end == null) return null;
  if (start == null || end == null || start == end) return kNeedStartAndEnd;
  return null;
}

const kMaxSubjects = 30;
const kMaxSubjectLength = 60;

String? validateSubject(String v, List<String> existing) {
  final t = v.trim();
  if (t.isEmpty) return 'اكتب اسم المادة';
  if (t.length > kMaxSubjectLength) return 'اسم المادة طويل';
  if (existing.contains(t)) return 'المادة دي موجودة قبل كده';
  if (existing.length >= kMaxSubjects) return 'على الأكتر $kMaxSubjects مادة';
  return null;
}

/// Parses a whole-number input within [min]..[max] (Arabic digits accepted).
int? parseIntIn(String v, int min, int max) {
  final t = normalizeDigits(v).trim();
  if (!RegExp(r'^\d{1,3}$').hasMatch(t)) return null;
  final n = int.parse(t);
  return n < min || n > max ? null : n;
}

/// A percent 0..100 with at most 2 decimals, as the JSON number the contract wants
/// (ruling P3-11). Accepts Arabic digits and `٫`/`،`/`,` as the separator.
num? parsePercent(String v) {
  final t = normalizeDigits(v).trim().replaceAll(RegExp('[٫،,]'), '.');
  if (!RegExp(r'^\d{1,3}(\.\d{1,2})?$').hasMatch(t)) return null;
  final n = num.parse(t);
  return n < 0 || n > 100 ? null : n;
}

const kMaxExemptionReasons = 50;
final _keyRe = RegExp(r'^[a-z0-9_]{1,32}$');

String? validateExemptionLabel(String v) {
  final t = v.trim();
  if (t.isEmpty) return 'اكتب اسم السبب';
  if (t.length > 100) return 'اسم السبب طويل (الحد 100 حرف)';
  return null;
}

/// A key for a new reason: the label itself when it is plain Latin, otherwise
/// `reason_<n>` with the smallest free `n`. Always matches `^[a-z0-9_]{1,32}$`
/// and is not in [used]; the number is max(existing `reason_<n>`) + 1.
String exemptionKeyFor(String label, Set<String> used) {
  final slug = label
      .trim()
      .toLowerCase()
      .replaceAll(RegExp('[^a-z0-9]+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');
  final latin = !RegExp('[^\u0000-\u007f]').hasMatch(label);
  if (latin && _keyRe.hasMatch(slug) && !used.contains(slug)) return slug;
  // max(existing n) + 1: a key freed by a delete is never handed out again.
  var n = 1;
  for (final k in used) {
    final m = RegExp(r'^reason_(\d+)$').firstMatch(k);
    if (m != null) {
      final v = int.parse(m.group(1)!) + 1;
      if (v > n) n = v;
    }
  }
  return 'reason_$n';
}
