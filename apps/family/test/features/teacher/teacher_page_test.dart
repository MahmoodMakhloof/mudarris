import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_family/app/app.dart';
import 'package:mudarris_family/app/di.dart';
import 'package:mudarris_family/core/labels.dart';
import 'package:mudarris_family/core/url_opener.dart';
import 'package:mudarris_family/data/keyring_store.dart';
import 'package:mudarris_family/features/money/contact.dart';
import 'package:mudarris_family/features/teacher/teacher_page.dart';

import '../home/home_fixtures.dart';
import '../month/month_harness.dart';

const _path = '/family/teacher';

class FakeUrlOpener implements UrlOpener {
  final opened = <Uri>[];
  bool result = true;
  @override
  Future<bool> open(Uri uri) async {
    opened.add(uri);
    return result;
  }
}

Map<String, Object?> _teacher({
  String? phone = '01012345678',
  Object? slogan = 'نتعلم بشغف',
  String? bio = 'عشر سنين خبرة.',
  List<Map<String, Object?>> links = const [],
  List<String> grades = const ['1st_secondary', '3rd_preparatory'],
  String honorific = 'ustaz',
  String gender = 'male',
}) => {
  ...teacherJson(),
  'contactPhone': phone,
  'slogan': slogan,
  'bio': bio,
  'links': links,
  'gradesTaught': grades,
  'subjects': ['رياضيات', 'علوم'],
  'honorific': honorific,
  'gender': gender,
};

Future<(MonthHarness, FakeUrlOpener)> _open(
  WidgetTester t, {
  Object? teacher,
  FamilyScope scope = FamilyScope.parent,
  bool go = true,
}) async {
  t.view.physicalSize = const Size(800, 3000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final h = await bootMonth(
    t,
    serverScope: scope,
    bodies: {_path: teacher ?? _teacher()},
  );
  final opener = FakeUrlOpener();
  getIt
    ..unregister<UrlOpener>()
    ..registerSingleton<UrlOpener>(opener);
  await t.pumpWidget(FamilyApp(router: h.router));
  h.router.go(go ? '/child/${h.groupId}/teacher' : '/child/${h.groupId}');
  await settleMonth(t);
  return (h, opener);
}

void main() {
  setUp(() async => resetDependencies());
  tearDown(() async => resetDependencies());

  test('wa.me without a text is the bare number link', () {
    expect(waMeUrl('01012345678'), 'https://wa.me/201012345678');
    expect(waMeUrl('abc'), isNull);
  });

  testWidgets('shows the title with name, slogan, bio, subjects and grades', (
    t,
  ) async {
    await _open(t);
    expect(find.byType(TeacherPage), findsOneWidget);
    expect(find.text('أستاذ أ. سامي'), findsOneWidget);
    expect(find.text('نتعلم بشغف'), findsOneWidget);
    expect(find.text('عشر سنين خبرة.'), findsOneWidget);
    expect(find.text('رياضيات'), findsOneWidget);
    expect(find.text('الصف الأول الثانوي'), findsOneWidget);
    expect(find.text('الصف الثالث الإعدادي'), findsOneWidget);
    expect(find.text('1st_secondary'), findsNothing);
  });

  testWidgets('a null slogan or bio hides the row', (t) async {
    await _open(t, teacher: _teacher(slogan: null, bio: null));
    expect(find.byKey(const Key('teacher-slogan')), findsNothing);
    expect(find.byKey(const Key('teacher-bio')), findsNothing);
    expect(find.text('أستاذ أ. سامي'), findsOneWidget);
  });

  testWidgets('contactPhone 01012345678 opens https://wa.me/201012345678', (
    t,
  ) async {
    final (_, opener) = await _open(t);
    await t.tap(find.byKey(const Key('teacher-whatsapp')));
    await t.pump();
    expect(opener.opened.map((u) => u.toString()), [
      'https://wa.me/201012345678',
    ]);
  });

  testWidgets('the call button opens the dialer', (t) async {
    final (_, opener) = await _open(t);
    await t.tap(find.byKey(const Key('teacher-call')));
    await t.pump();
    expect(opener.opened.single.scheme, 'tel');
    expect(opener.opened.single.path, '01012345678');
  });

  testWidgets('no phone: no contact buttons', (t) async {
    await _open(t, teacher: _teacher(phone: null));
    expect(find.byKey(const Key('teacher-whatsapp')), findsNothing);
    expect(find.byKey(const Key('teacher-call')), findsNothing);
  });

  testWidgets('links: icon per platform, opened externally, unknown generic', (
    t,
  ) async {
    final (_, opener) = await _open(
      t,
      teacher: _teacher(
        links: [
          {'platform': 'youtube', 'url': 'https://youtube.com/@sami'},
          {'platform': 'telegram', 'url': 'https://t.me/sami'},
          {'platform': 'mastodon', 'url': 'https://example.org/sami'},
          {'platform': 'website', 'url': 'javascript:alert(1)'},
        ],
      ),
    );
    expect(find.byIcon(Icons.smart_display_rounded), findsOneWidget);
    expect(find.byIcon(Icons.telegram_rounded), findsOneWidget);
    expect(find.byIcon(Icons.link_rounded), findsOneWidget);
    // A non-http(s) link is never shown.
    expect(find.byIcon(Icons.language_rounded), findsNothing);
    await t.tap(find.byKey(const Key('teacher-link-telegram')));
    await t.pump();
    expect(opener.opened.single.toString(), 'https://t.me/sami');
  });

  testWidgets('a malformed link is hidden, never parsed on tap', (t) async {
    await _open(
      t,
      teacher: _teacher(
        links: [
          {'platform': 'youtube', 'url': 'https://youtube.com/@sami'},
          {'platform': 'website', 'url': 'https://example.org:port/x'},
          {'platform': 'telegram', 'url': 'http://[::1'},
        ],
      ),
    );
    expect(find.byKey(const Key('teacher-link-youtube')), findsOneWidget);
    expect(find.byKey(const Key('teacher-link-website')), findsNothing);
    expect(find.byKey(const Key('teacher-link-telegram')), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('a failed WhatsApp open shows the teacher-page string', (
    t,
  ) async {
    final (_, opener) = await _open(t);
    opener.result = false;
    await t.tap(find.byKey(const Key('teacher-whatsapp')));
    await t.pump();
    expect(find.text(teacherWhatsappFailed), findsOneWidget);
  });

  testWidgets('every known platform has its own icon', (t) async {
    final icons = {for (final p in FamilyLinkPlatform.values) p: linkIcon(p)};
    expect(icons[FamilyLinkPlatform.unknown], Icons.link_rounded);
    final known = icons.entries.where(
      (e) => e.key != FamilyLinkPlatform.unknown,
    );
    expect(known.map((e) => e.value).toSet(), hasLength(known.length));
    expect(known.map((e) => e.value), isNot(contains(Icons.link_rounded)));
  });

  testWidgets('the honorific table drives the title', (t) async {
    await _open(t, teacher: _teacher(honorific: 'mister'));
    expect(find.text('مستر أ. سامي'), findsOneWidget);
  });

  testWidgets('a student entry sees the same teacher page', (t) async {
    await _open(t, scope: FamilyScope.student);
    expect(find.byType(TeacherPage), findsOneWidget);
    expect(find.text('نتعلم بشغف'), findsOneWidget);
  });

  testWidgets('the shell header avatar opens the teacher page', (t) async {
    final (h, _) = await _open(t, go: false);
    expect(find.byType(TeacherPage), findsNothing);
    await t.tap(find.byKey(const Key('open-teacher')));
    await settleMonth(t);
    expect(find.byType(TeacherPage), findsOneWidget);
    expect(
      h.router.routerDelegate.currentConfiguration.last.matchedLocation,
      '/child/${h.groupId}/teacher',
    );
  });

  testWidgets('P4-15d: undecodable body rechecks once, keeps key', (t) async {
    final (h, _) = await _open(t, teacher: {'garbage': true}, go: false);
    await t.tap(find.byKey(const Key('open-teacher')));
    await settleMonth(t);
    expect(h.fake.requests.where((r) => r.path == '/family/me'), hasLength(1));
    expect(find.text(homeRetry), findsOneWidget);
    expect(
      (await t.runAsync(() => getIt<KeyringStore>().entries()))!,
      hasLength(1),
    );
  });

  testWidgets('P4-403: a 403 rechecks once and keeps the key', (t) async {
    final (h, _) = await _open(t, go: false);
    await t.tap(find.byKey(const Key('open-teacher')));
    await settleMonth(t);
    expect(find.byType(TeacherPage), findsOneWidget);
    // The code was re-issued: the next refresh is refused with 403.
    h.fake.force(_path, 403);
    final refresh = t.state<RefreshIndicatorState>(
      find.descendant(
        of: find.byType(TeacherPage),
        matching: find.byType(RefreshIndicator),
      ),
    );
    unawaited(refresh.show());
    await settleMonth(t);
    expect(h.fake.requests.where((r) => r.path == '/family/me'), hasLength(1));
    expect(
      (await t.runAsync(() => getIt<KeyringStore>().entries()))!,
      hasLength(1),
    );
  });
}
