import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/features/exam_server/data/exam_server_content.dart';
import 'package:mudarris_teacher/features/exam_server/data/exam_server_pages.dart';
import 'package:mudarris_teacher/features/exam_server/data/exam_server_strings.dart';

void main() {
  final pages = ExamPages(
    loadAsset: (p) => File(p).readAsString(),
    login: const ExamServerStrings('المستر').login,
    exam: const ExamServerStrings('المستر').exam,
  );
  const brand = ExamBrand(displayName: 'سامي', title: 'مستر', subject: 'math');

  test('both pages fill every placeholder and carry no logo', () async {
    for (final html in [
      await pages.loginPage(brand),
      await pages.examPage(brand),
    ]) {
      expect(html, isNot(contains('{{')));
      expect(html, contains('سامي'));
      expect(html.toLowerCase(), isNot(contains('badawy')));
      expect(html, isNot(contains('<img src="/logo')));
    }
  });

  test('the login page posts the card code and polls on 202', () async {
    final html = await pages.loginPage(brand);
    expect(html, contains('cardCode'));
    expect(html, contains('pollAfterMs'));
  });

  group('numericMatches', () {
    test('compares as numbers, not strings', () {
      expect(numericMatches('5', ['5']), isTrue);
      expect(numericMatches('5.0', ['5']), isTrue);
      expect(numericMatches('1/2', ['0.5']), isTrue);
      expect(numericMatches('6', ['5']), isFalse);
      expect(numericMatches('', ['5']), isFalse);
      expect(numericMatches('abc', ['5']), isFalse);
    });
  });

  test('script data cannot break out of its tag', () async {
    const evil = '</script><img src=x onerror=alert(1)> & \u2028 \u2029';
    final hostile = ExamPages(
      loadAsset: (p) => File(p).readAsString(),
      login: const {'x': evil},
      exam: const {'x': evil},
    );
    final clean = ExamPages(
      loadAsset: (p) => File(p).readAsString(),
      login: const {'x': 'ok'},
      exam: const {'x': 'ok'},
    );
    for (final pick in [
      (ExamPages p) => p.loginPage(brand),
      (ExamPages p) => p.examPage(brand),
    ]) {
      final bad = await pick(hostile);
      final good = await pick(clean);
      expect(
        '</script>'.allMatches(bad).length,
        '</script>'.allMatches(good).length,
      );
      expect(bad, isNot(contains('<img src=x')));
      expect(bad, isNot(contains('\u2028')));
      expect(bad, contains(r'\u003c/script\u003e'));
    }
  });
}
