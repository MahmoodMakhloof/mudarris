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
    test('sapphire accent only moves secondary/accent ($b)', () {
      final base = teacherTheme(b, brand());
      final t = teacherTheme(b, brand(accent: 'sapphire'));
      expect(t.extension<MdColors>()!.accent, const Color(0xFF2B4C8C));
      expect(t.colorScheme.secondary, const Color(0xFF2B4C8C));
      expect(t.colorScheme.primary, base.colorScheme.primary);
      expect(t.scaffoldBackgroundColor, base.scaffoldBackgroundColor);
      expect(t.colorScheme.surface, base.colorScheme.surface);
    });
  }

  test('null accent is Phase 0 gold and the default theme', () {
    final t = teacherTheme(Brightness.light, brand());
    expect(t.colorScheme.primary, const Color(0xFFC9A45C));
    expect(t.extension<MdColors>()!.accent, const Color(0xFFC9A45C));
    expect(t.scaffoldBackgroundColor, MdTheme.light().scaffoldBackgroundColor);
  });

  test('hex accent maps to the nearest curated accent', () {
    final t = teacherTheme(Brightness.light, brand(accent: '#2B4C8D'));
    expect(t.extension<MdColors>()!.accent, const Color(0xFF2B4C8C));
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
