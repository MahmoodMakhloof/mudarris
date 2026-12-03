import 'package:mudarris_api/mudarris_api.dart';

// Ruling P4-2: the only file in lib/ that holds the honorific strings (the
// legacy-copy guard allows `المستر` here and nowhere else). Same four-row
// table as the Phase 3 teacher app.

FamilyHonorific _resolve(FamilyHonorific h, FamilyTeacherGender g) {
  if (h != FamilyHonorific.unknown) return h;
  // A newer server honorific this build cannot read: fall back on the gender.
  return g == FamilyTeacherGender.female
      ? FamilyHonorific.ustaza
      : FamilyHonorific.ustaz;
}

/// `مستر`, `أستاذ`, `مس` or `أستاذة`.
String honorificTitle(FamilyHonorific h, FamilyTeacherGender g) =>
    switch (_resolve(h, g)) {
      FamilyHonorific.mister => 'مستر',
      FamilyHonorific.ustaz || FamilyHonorific.unknown => 'أستاذ',
      FamilyHonorific.miss => 'مس',
      FamilyHonorific.ustaza => 'أستاذة',
    };

/// The definite form: `المستر`, `الأستاذ`, `المس`, `الأستاذة`.
String honorificThe(FamilyHonorific h, FamilyTeacherGender g) =>
    switch (_resolve(h, g)) {
      FamilyHonorific.mister => 'المستر',
      FamilyHonorific.ustaz || FamilyHonorific.unknown => 'الأستاذ',
      FamilyHonorific.miss => 'المس',
      FamilyHonorific.ustaza => 'الأستاذة',
    };
