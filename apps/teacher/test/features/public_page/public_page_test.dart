import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as im;
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_teacher/core/pdf_out.dart';
import 'package:mudarris_teacher/features/public_page/page_poster_pdf.dart';
import 'package:mudarris_teacher/features/public_page/page_preview.dart';
import 'package:mudarris_teacher/features/public_page/page_words_page.dart';
import 'package:mudarris_teacher/features/public_page/public_page_page.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../support/eventually.dart';
import '../../support/fake_auth_cubit.dart';
import '../../support/fake_profile.dart';
import '../../support/pump_app.dart';

Uint8List _photo(int w, int h) => Uint8List.fromList(
  im.encodePng(
    im.fill(
      im.Image(width: w, height: h),
      color: im.ColorRgb8(20, 90, 160),
    ),
  ),
);

void main() {
  late FakeProfileAccess profile;
  late List<String> routes;
  late List<Uri> opened;
  late List<String> out;
  Uint8List? picked;

  setUp(() {
    profile = FakeProfileAccess(
      profileJson(
        name: 'أحمد حسن',
        subjects: ['فيزياء'],
        slogan: 'الفيزياء تتفهم',
      ),
    )..slug = 'ahmed-hassan';
    routes = [];
    opened = [];
    out = [];
    picked = null;
  });

  PdfOut to(String where) => (pdf, name) async {
    out.add('$where:$name:${pdf.length > 1000}');
    return true;
  };

  Future<void> pump(WidgetTester tester, {List<String>? perms}) async {
    tallScreen(tester);
    await tester.pumpWidget(
      wrapApp(
        FakeAuthCubit(
          readyAs(perms == null ? 'owner' : 'assistant', perms ?? const []),
        ),
        PublicPagePage(
          profile: profile,
          onOpen: routes.add,
          pick: () async => picked,
          launch: (uri) async {
            opened.add(uri);
            return true;
          },
          print: to('print'),
          share: to('share'),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('how it looks, and how it is sent', (tester) async {
    await pump(tester);
    final preview = find.byType(PagePreview);
    for (final t in ['مدرس فيزياء', 'مستر أحمد حسن', 'الفيزياء تتفهم', 'أ']) {
      expect(
        find.descendant(of: preview, matching: find.text(t)),
        findsOneWidget,
      );
    }
    expect(find.text('mudarris.online/ahmed-hassan'), findsOneWidget);

    await tester.tap(find.byKey(const Key('sendPage')));
    final text = opened.single.queryParameters['text']!;
    expect(text, startsWith('صفحة مستر أحمد حسن: المواعيد، والتسجيل'));
    expect(text, endsWith('https://mudarris.online/ahmed-hassan'));
    await tester.tap(find.byKey(const Key('openPage')));
    expect(opened.last, Uri.parse('https://mudarris.online/ahmed-hassan'));

    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await tester.tap(find.byKey(const Key('copyPage')));
    await tester.pumpAndSettle();
    expect(copied, 'https://mudarris.online/ahmed-hassan');

    await tester.tap(find.byKey(const Key('showPageCode')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pageQr')), findsOneWidget);
    expect(find.byType(QrImageView), findsOneWidget);
  });

  testWidgets('its colour and its switches are saved at once', (tester) async {
    await pump(tester);
    await tester.tap(find.byKey(const Key('accent:violet')));
    await tester.tap(find.byKey(const Key('pageShowSchedule')));
    await tester.tap(find.byKey(const Key('registrationOpen')));
    await tester.pumpAndSettle();
    expect(profile.patches, [
      {'accent': 'violet'},
      {'pageShowSchedule': true},
      {'registrationOpen': false},
    ]);
    // The one it has already asks for nothing.
    await tester.tap(find.byKey(const Key('accent:green')));
    expect(profile.patches, hasLength(3));
  });

  testWidgets('a picture is cut on the phone, sent, and can be taken off', (
    tester,
  ) async {
    await pump(tester);
    picked = _photo(900, 1200);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('picture:logo')));
      await eventually(() => profile.mediaSets.isNotEmpty);
    });
    await tester.pumpAndSettle();
    final (kind, size, type) = profile.mediaSets.single;
    expect((kind, type), (PageMedia.logo, 'image/jpeg'));
    expect(size, lessThan(512 * 1024));
    expect(
      find.descendant(
        of: find.byType(PagePreview),
        matching: find.byType(Image),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('remove:logo')));
    await tester.pumpAndSettle();
    expect(profile.pictures, isEmpty);
    expect(find.byKey(const Key('remove:logo')), findsNothing);
  });

  testWidgets('a picture that is no use, or no net, is said on its row', (
    tester,
  ) async {
    await pump(tester);
    picked = _photo(600, 400);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('picture:cover')));
      await Future<void>.delayed(const Duration(seconds: 1));
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('الصورة صغيرة على الغلاف'), findsOneWidget);
    expect(profile.mediaSets, isEmpty);

    profile.mediaError = NetworkException('offline');
    picked = _photo(1600, 900);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('picture:cover')));
      await Future<void>.delayed(const Duration(seconds: 1));
    });
    await tester.pumpAndSettle();
    expect(find.text('رفع الصورة محتاج إنترنت.'), findsOneWidget);
    // Choosing nothing changes nothing.
    picked = null;
    await tester.tap(find.byKey(const Key('picture:logo')));
    await tester.pumpAndSettle();
    expect(profile.mediaSets, isEmpty);
  });

  testWidgets('the poster is printed or sent', (tester) async {
    await pump(tester);
    for (final (key, name) in [
      ('printPoster', 'print'),
      ('sharePoster', 'share'),
    ]) {
      final before = out.length;
      await tester.runAsync(() async {
        await tester.tap(find.byKey(Key(key)));
        await eventually(() => out.length > before);
      });
      await tester.pumpAndSettle();
      expect(out.last, '$name:mudarris-page:true');
    }
  });

  testWidgets('without the net and never heard: no address, and it says why', (
    tester,
  ) async {
    profile
      ..slug = null
      ..slugReadError = NetworkException('offline');
    await pump(tester);
    expect(find.byKey(const Key('pageOffline')), findsOneWidget);
    expect(find.byKey(const Key('sendPage')), findsNothing);
    expect(find.byKey(const Key('printPoster')), findsNothing);
    expect(find.byType(PagePreview), findsOneWidget);
  });

  testWidgets('its words and links are a tap away, and need the settings', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byKey(const Key('pageWords')));
    await tester.tap(find.byKey(const Key('pageLinks')));
    expect(routes, ['/more/settings/page/words', '/more/settings/links']);
    await pump(tester, perms: const ['view_students']);
    expect(find.byType(PagePreview), findsNothing);
  });

  group('the words', () {
    Future<void> open(WidgetTester tester) async {
      tallScreen(tester);
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs('owner')),
          PageWordsPage(profile: profile),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('a bad phone is refused; an Arabic-digit phone is accepted', (
      tester,
    ) async {
      await open(tester);
      final phone = find.byKey(const Key('contactPhone'));
      await tester.enterText(phone, '123');
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      expect(find.text('ده مش رقم موبايل مصري'), findsOneWidget);
      expect(profile.patches, isEmpty);
      await tester.enterText(phone, '٠١٠١٢٣٤٥٦٧٨');
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      expect(profile.patches.single, {'contactPhone': '01012345678'});
    });

    testWidgets('only what changed is saved, and emptied is none', (
      tester,
    ) async {
      await open(tester);
      await tester.enterText(find.byKey(const Key('slogan')), '  ');
      await tester.enterText(find.byKey(const Key('bio')), ' بدرّس من 2010 ');
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      expect(profile.patches.single, {'slogan': null, 'bio': 'بدرّس من 2010'});
    });
  });

  test('the poster is one page with an address a person can type', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    Future<String> poster({bool open = true, Uint8List? logo}) async =>
        String.fromCharCodes(
          await buildPagePoster(
            PagePoster(
              name: 'مستر أحمد حسن',
              subject: 'مدرس فيزياء',
              grades: const ['الأول الثانوي', 'التاني الثانوي'],
              address: 'mudarris.online/ahmed-hassan',
              canRegister: open,
              accent: MdAccent.violet,
              logo: logo,
              phone: '01012345678',
            ),
            compress: false,
          ),
        );
    final pdf = await poster();
    expect(RegExp(r'/Type\s*/Page(?!s)').allMatches(pdf), hasLength(1));
    int pictures(String s) => '/Subtype/Image'.allMatches(s).length;
    final withLogo = await poster(
      logo: Uint8List.fromList(im.encodeJpg(im.Image(width: 64, height: 64))),
    );
    // One more and none fewer: nothing was left out to make room for it.
    expect(pictures(withLogo), pictures(pdf) + 1);
  });
}
