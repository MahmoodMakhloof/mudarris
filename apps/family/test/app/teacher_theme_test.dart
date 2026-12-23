import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_family/app/teacher_theme.dart';

TeacherBrand brand({String? accent, String? logo}) => TeacherBrand.fromJson({
  'tenantId': 't1',
  'displayName': 'مدرس',
  'branding': {'accentColor': accent, 'logoUrl': logo},
});

void main() {
  for (final b in Brightness.values) {
    test('blue accent only moves secondary/accent ($b)', () {
      final base = teacherTheme(b, brand());
      final t = teacherTheme(b, brand(accent: 'blue'));
      expect(t.extension<MdColors>()!.accent, const Color(0xFF255FCF));
      expect(t.colorScheme.secondary, const Color(0xFF255FCF));
      expect(t.colorScheme.primary, base.colorScheme.primary);
      expect(t.scaffoldBackgroundColor, base.scaffoldBackgroundColor);
      expect(t.colorScheme.surface, base.colorScheme.surface);
    });
  }

  test('null accent is the brand green and the default theme', () {
    final t = teacherTheme(Brightness.light, brand());
    expect(t.colorScheme.primary, const Color(0xFF0B7A5C));
    expect(t.extension<MdColors>()!.accent, const Color(0xFF0B7A5C));
    expect(t.scaffoldBackgroundColor, MdTheme.light().scaffoldBackgroundColor);
  });

  test('the band is the same solid colour in the dark theme', () {
    for (final b in [brand(), brand(accent: 'pink')]) {
      final dark = teacherTheme(Brightness.dark, b).extension<MdColors>()!;
      expect(dark.accent, teacherAccent(b).color);
      expect(dark.onAccent, teacherAccent(b).on);
    }
  });

  test('hex accent maps to the nearest curated accent', () {
    final t = teacherTheme(Brightness.light, brand(accent: '#255FD0'));
    expect(t.extension<MdColors>()!.accent, const Color(0xFF255FCF));
  });

  testWidgets('avatar: monogram without a logo, image with one', (
    tester,
  ) async {
    Future<void> pump(TeacherBrand b) => tester.pumpWidget(
      MaterialApp(
        theme: MdTheme.light(),
        home: Scaffold(body: TeacherAvatar(b)),
      ),
    );
    await pump(brand());
    expect(find.text('م'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    await pump(brand(logo: 'https://example.com/l.png'));
    expect(find.byType(Image), findsOneWidget);
  });
}
