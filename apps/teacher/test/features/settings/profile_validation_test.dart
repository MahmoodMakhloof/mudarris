import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/features/settings/profile_validation.dart';

void main() {
  test('honorific fixes the gender like the server rule', () {
    expect(genderOf(Honorific.mister), Gender.male);
    expect(genderOf(Honorific.ustaz), Gender.male);
    expect(genderOf(Honorific.miss), Gender.female);
    expect(genderOf(Honorific.ustaza), Gender.female);
    expect(honorificMatchesGender(Honorific.miss, Gender.male), isFalse);
  });

  test('quiet hours: both or none, and different', () {
    expect(validateQuietHours(null, null), isNull);
    expect(validateQuietHours(22, 7), isNull);
    expect(validateQuietHours(22, null), kNeedStartAndEnd);
    expect(validateQuietHours(null, 7), kNeedStartAndEnd);
    expect(validateQuietHours(7, 7), kNeedStartAndEnd);
  });

  test('parsePercent: Arabic digits, 2 decimals, 0..100', () {
    expect(parsePercent('١٢٫٥'), 12.5);
    expect(parsePercent('50'), 50);
    expect(parsePercent('0'), 0);
    expect(parsePercent('100'), 100);
    expect(parsePercent('100.01'), isNull);
    expect(parsePercent('12.555'), isNull);
    expect(parsePercent('-1'), isNull);
    expect(parsePercent(''), isNull);
    expect(parsePercent('abc'), isNull);
  });

  test('parseIntIn bounds', () {
    expect(parseIntIn('٢٥', 1, 28), 25);
    expect(parseIntIn('0', 1, 28), isNull);
    expect(parseIntIn('29', 1, 28), isNull);
    expect(parseIntIn('1.5', 1, 28), isNull);
  });

  test('exemption keys match the server regex and never collide', () {
    final re = RegExp(r'^[a-z0-9_]{1,32}$');
    expect(exemptionKeyFor('يتيم', {}), 'reason_1');
    expect(exemptionKeyFor('يتيم', {'reason_1'}), 'reason_2');
    expect(exemptionKeyFor('يتيم', {'reason_2'}), 'reason_3');
    expect(exemptionKeyFor('Orphan', {}), 'orphan');
    expect(exemptionKeyFor('Orphan', {'orphan'}), 'reason_1');
    // Freed keys are never reused: max(existing n) + 1.
    expect(exemptionKeyFor('يتيم', {'reason_1', 'reason_3'}), 'reason_4');
    expect(exemptionKeyFor('يتيم', {'reason_5'}), 'reason_6');
    expect(exemptionKeyFor('A' * 40, {}), startsWith('reason_'));
    for (final l in ['يتيم', 'Orphan', 'a b', 'A' * 40, 'x؟']) {
      expect(re.hasMatch(exemptionKeyFor(l, {'reason_1'})), isTrue, reason: l);
    }
  });
}
