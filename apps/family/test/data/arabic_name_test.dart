import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_family/data/arabic_name.dart';

void main() {
  test('strips tashkeel, collapses spaces', () {
    expect(normalizeArabicName('عُمَر  أحمد'), 'عمر احمد');
  });
  test('letter folding and tatweel', () {
    expect(normalizeArabicName('إيمان'), 'ايمان');
    expect(normalizeArabicName('آمنة'), 'امنه');
    expect(normalizeArabicName('ٱلله'), 'الله');
    expect(normalizeArabicName('مصطفى'), 'مصطفي');
    expect(normalizeArabicName('مؤمن'), 'مومن');
    expect(normalizeArabicName('هيئة'), 'هييه');
    expect(normalizeArabicName('محمـــد'), 'محمد');
    expect(normalizeArabicName('  Ali   KHAN '), 'ali khan');
    expect(normalizeArabicName('بَابٰ'), 'باب');
  });
}
