// Pixel goldens are rendered on macOS and compared locally only; CI runs
// `flutter test --exclude-tags golden` (preflight C3).
@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_design/mudarris_design.dart';

const _sheetSize = Size(390, 1600);

Future<void> _loadFonts() async {
  // Consumer apps see this package's fonts as packages/mudarris_design/<Family>
  // (final review C1), and MdType names them that way, so register them so.
  final families = <String, List<String>>{
    'packages/mudarris_design/ElMessiri': [
      'fonts/ElMessiri-SemiBold.ttf',
      'fonts/ElMessiri-Bold.ttf',
    ],
    'packages/mudarris_design/IBMPlexSansArabic': [
      'fonts/IBMPlexSansArabic-Light.ttf',
      'fonts/IBMPlexSansArabic-Regular.ttf',
      'fonts/IBMPlexSansArabic-Medium.ttf',
      'fonts/IBMPlexSansArabic-SemiBold.ttf',
      'fonts/IBMPlexSansArabic-Bold.ttf',
    ],
    'MaterialIcons': ['fonts/MaterialIcons-Regular.otf'],
  };
  for (final entry in families.entries) {
    final loader = FontLoader(entry.key);
    for (final path in entry.value) {
      loader.addFont(rootBundle.load(path));
    }
    await loader.load();
  }
}

/// Every component and state on one 390×1600 RTL sheet (test-only).
class ComponentSheet extends StatelessWidget {
  const ComponentSheet({super.key});

  static const _navItems = [
    MdNavItem(icon: Icons.home_outlined, label: 'الرئيسية'),
    MdNavItem(icon: Icons.people_outline, label: 'الطلاب'),
    MdNavItem(icon: Icons.groups_outlined, label: 'المجموعات'),
    MdNavItem(icon: Icons.receipt_long_outlined, label: 'الفواتير'),
    MdNavItem(icon: Icons.more_horiz, label: 'المزيد'),
  ];

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    void noop() {}

    Widget heading(String text) => Padding(
      padding: const EdgeInsetsDirectional.only(top: 12, bottom: 4),
      child: Text(text, style: MdType.titleM.copyWith(color: c.text)),
    );

    // Enabled (with an icon) · disabled · loading, per kind.
    Widget buttonRow(MdButtonKind kind, String label) => Padding(
      padding: const EdgeInsetsDirectional.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: MdButton(
              label: label,
              kind: kind,
              icon: Icons.add,
              onPressed: noop,
              expand: true,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: MdButton(label: label, kind: kind, expand: true),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: MdButton(
              label: label,
              kind: kind,
              onPressed: noop,
              loading: true,
              expand: true,
            ),
          ),
        ],
      ),
    );

    return ColoredBox(
      color: c.bg,
      child: SizedBox.fromSize(
        size: _sheetSize,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  heading('الأزرار'),
                  buttonRow(MdButtonKind.primary, 'أساسي'),
                  buttonRow(MdButtonKind.secondary, 'ثانوي'),
                  buttonRow(MdButtonKind.ghost, 'شفاف'),
                  buttonRow(MdButtonKind.danger, 'حذف'),
                  heading('الحقول'),
                  const MdTextField(label: 'اسم الطالب', hint: 'يوسف أحمد'),
                  const SizedBox(height: 8),
                  const MdTextField(
                    label: 'رقم الموبايل',
                    hint: '01xxxxxxxxx',
                    error: 'الرقم مش صحيح',
                    keyboardType: TextInputType.phone,
                  ),
                  heading('الكروت'),
                  const Row(
                    children: [
                      Expanded(
                        child: MdCard(
                          child: _CardBody(
                            caption: 'الحضور',
                            value: '7 / 8',
                            note: 'غاب الخميس',
                          ),
                        ),
                      ),
                      SizedBox(width: 8),
                      Expanded(
                        child: MdCard(
                          inverse: true,
                          child: _CardBody(
                            caption: 'الواجب',
                            value: '6 / 7',
                            note: 'واجب واحد ناقص',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const MdStatCard(
                    caption: 'تحصيل نوفمبر',
                    value: '48,250 ج',
                    badge: '82% من المتوقع',
                    progress: 0.82,
                    footerStart: '37 فاتورة متأخرة',
                    footerEnd: '10,600 ج متبقي',
                  ),
                  heading('الصفوف والحالات'),
                  const MdListRow(
                    title: 'تالتة ثانوي – أ',
                    subtitle: '4:00 م – سنتر النور – 28 طالب',
                    trailing: MdPill(
                      label: 'الحضور اتاخد',
                      tone: MdPillTone.ok,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const MdListRow(
                    title: 'تانية ثانوي – ب',
                    subtitle: '6:30 م – أونلاين – 34 طالب',
                    leading: Icon(Icons.wifi_tethering, size: 22),
                    trailing: MdPill(
                      label: 'امسح الحضور',
                      tone: MdPillTone.inverse,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const MdListRow(
                    title: 'امتحان الشهر – تالتة',
                    subtitle: '8:00 م – 62 طالب – 20 سؤال',
                    trailing: MdPill(
                      label: 'جاهز',
                      tone: MdPillTone.goldOutline,
                    ),
                  ),
                  const SizedBox(height: 10),
                  const Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      MdPill(label: 'عادي'),
                      MdPill(label: 'مدفوعة', tone: MdPillTone.ok),
                      MdPill(label: 'متأخرة', tone: MdPillTone.warn),
                      MdPill(label: 'مميز', tone: MdPillTone.gold),
                      MdPill(label: 'جاهز', tone: MdPillTone.goldOutline),
                      MdPill(label: 'عكسي', tone: MdPillTone.inverse),
                    ],
                  ),
                  heading('الحوار والحالة الفاضية'),
                  MdDialog(
                    title: 'حذف الطالب؟',
                    body:
                        'هيتشال من كل المجموعات، ومش هتقدر ترجع في الخطوة دي.',
                    actions: [
                      MdButton(
                        label: 'إلغاء',
                        kind: MdButtonKind.ghost,
                        onPressed: noop,
                      ),
                      MdButton(
                        label: 'حذف',
                        kind: MdButtonKind.danger,
                        onPressed: noop,
                      ),
                    ],
                  ),
                  const MdEmptyState(
                    title: 'مفيش طلاب لسه',
                    body: 'ضيف أول طالب عشان تبدأ.',
                    action: MdButton(
                      label: 'إضافة طالب',
                      kind: MdButtonKind.secondary,
                      onPressed: _noop,
                    ),
                  ),
                ],
              ),
            ),
            const Spacer(),
            MdBottomNav(items: _navItems, index: 0, onChanged: (_) {}),
          ],
        ),
      ),
    );
  }
}

void _noop() {}

class _CardBody extends StatelessWidget {
  const _CardBody({
    required this.caption,
    required this.value,
    required this.note,
  });

  final String caption;
  final String value;
  final String note;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(caption, style: MdType.caption.copyWith(color: c.textMuted)),
        Text(value, style: MdType.titleL.copyWith(color: c.text)),
        Text(note, style: MdType.caption.copyWith(color: c.textMuted)),
      ],
    );
  }
}

Future<void> _pumpSheet(WidgetTester tester, ThemeData theme) async {
  tester.view
    ..physicalSize = _sheetSize
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme,
      home: const Directionality(
        textDirection: TextDirection.rtl,
        child: Material(
          type: MaterialType.transparency,
          child: ComponentSheet(),
        ),
      ),
    ),
  );
  // Advance the fake clock so the indeterminate spinners show an arc.
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('component sheet — light', (tester) async {
    await _pumpSheet(tester, MdTheme.light());
    await expectLater(
      find.byType(ComponentSheet),
      matchesGoldenFile('component_sheet_light.png'),
    );
  });

  testWidgets('component sheet — dark', (tester) async {
    await _pumpSheet(tester, MdTheme.dark());
    await expectLater(
      find.byType(ComponentSheet),
      matchesGoldenFile('component_sheet_dark.png'),
    );
  });
}
