import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_family/core/honorific.dart';

void main() {
  test('the four-row table, bare and definite', () {
    expect(
      honorificTitle(FamilyHonorific.mister, FamilyTeacherGender.male),
      'مستر',
    );
    expect(
      honorificTitle(FamilyHonorific.ustaz, FamilyTeacherGender.male),
      'أستاذ',
    );
    expect(
      honorificTitle(FamilyHonorific.miss, FamilyTeacherGender.female),
      'مس',
    );
    expect(
      honorificTitle(FamilyHonorific.ustaza, FamilyTeacherGender.female),
      'أستاذة',
    );
    expect(
      honorificThe(FamilyHonorific.mister, FamilyTeacherGender.male),
      'المستر',
    );
    expect(
      honorificThe(FamilyHonorific.ustaz, FamilyTeacherGender.male),
      'الأستاذ',
    );
    expect(
      honorificThe(FamilyHonorific.miss, FamilyTeacherGender.female),
      'المس',
    );
    expect(
      honorificThe(FamilyHonorific.ustaza, FamilyTeacherGender.female),
      'الأستاذة',
    );
  });

  test('an unknown honorific falls back on the gender', () {
    expect(
      honorificTitle(FamilyHonorific.unknown, FamilyTeacherGender.female),
      'أستاذة',
    );
    expect(
      honorificTitle(FamilyHonorific.unknown, FamilyTeacherGender.male),
      'أستاذ',
    );
    expect(
      honorificTitle(FamilyHonorific.unknown, FamilyTeacherGender.unknown),
      'أستاذ',
    );
  });
}
