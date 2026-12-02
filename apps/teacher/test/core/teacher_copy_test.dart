import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/core/egypt_defaults.dart';
import 'package:mudarris_teacher/core/teacher_copy.dart';

TeacherProfileRow profile(String honorific, {String gender = 'male'}) =>
    TeacherProfileRow.fromJson({
      'id': 't1',
      'displayName': 'سامي',
      'honorific': honorific,
      'gender': gender,
      'subjects': <String>[],
      'gradesTaught': <String>[],
      'timezone': 'Africa/Cairo',
      'currency': 'EGP',
      'contactPhone': null,
      'slogan': null,
      'bio': null,
      'registrationOpen': true,
      'dailySummaryEnabled': false,
      'dailySummaryHour': 20,
      'quietHoursStart': null,
      'quietHoursEnd': null,
      'billing': {
        'mode': 'monthly',
        'billDay': 1,
        'halfMonthThreshold': 15,
        'graceDays': 0,
        'siblingDiscountPercent': '0.00',
        'exemptionReasons': <Object>[],
      },
    });

void main() {
  test('title and definite form per honorific', () {
    const expected = {
      'mister': ('مستر', 'المستر'),
      'ustaz': ('أستاذ', 'الأستاذ'),
      'miss': ('مس', 'المس'),
      'ustaza': ('أستاذة', 'الأستاذة'),
    };
    for (final e in expected.entries) {
      final c = TeacherCopy(profile(e.key));
      expect(c.title, e.value.$1, reason: e.key);
      expect(c.the, e.value.$2, reason: e.key);
    }
  });

  test('ustaza the is الأستاذة', () {
    expect(
      TeacherCopy(profile('ustaza', gender: 'female')).the,
      'الأستاذة',
    );
  });

  test('titleWithName joins the title and the display name', () {
    expect(TeacherCopy(profile('miss')).titleWithName, 'مس سامي');
  });

  group('EgyptDefaults', () {
    test('stages, terms, timezone, currency', () {
      expect(EgyptDefaults.stages, ['primary', 'preparatory', 'secondary']);
      expect(EgyptDefaults.terms, {
        'term1': 'الترم الأول',
        'term2': 'الترم الثاني',
      });
      expect(EgyptDefaults.timezone, 'Africa/Cairo');
      expect(EgyptDefaults.currencyLabel, 'ج.م');
    });

    test('12 grades in contract order, each key ends with its stage', () {
      final keys = EgyptDefaults.grades.keys.toList();
      expect(keys, [
        '1st_primary', '2nd_primary', '3rd_primary', '4th_primary',
        '5th_primary', '6th_primary', '1st_preparatory', '2nd_preparatory',
        '3rd_preparatory', '1st_secondary', '2nd_secondary', '3rd_secondary',
      ]);
      for (final k in keys) {
        expect(
          EgyptDefaults.stages.any((s) => k.endsWith('_$s')),
          isTrue,
          reason: k,
        );
        expect(EgyptDefaults.stageOf(k), isIn(EgyptDefaults.stages));
      }
    });

    test('labels', () {
      expect(EgyptDefaults.grades['1st_primary'], 'الصف الأول الابتدائي');
      expect(EgyptDefaults.grades['6th_primary'], 'الصف السادس الابتدائي');
      expect(EgyptDefaults.grades['2nd_preparatory'], 'الصف الثاني الإعدادي');
      expect(EgyptDefaults.grades['3rd_secondary'], 'الصف الثالث الثانوي');
    });
  });
}
