import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

void main() {
  final site = Uri.parse('https://mudarris.online/api');
  late List<Uri> asked;
  late http.Response Function() answer;
  late DateTime now;

  String list({int build = 20, int min = 0, String version = '1.0.1'}) =>
      jsonEncode({
        'teacher': {'version': version, 'build': build, 'minBuild': min},
        'family': {'version': '9.9.9', 'build': 99, 'minBuild': 99},
      });

  setUp(() {
    asked = [];
    now = DateTime(2026, 12, 24, 9);
    answer = () => http.Response(list(), 200);
  });

  AppUpdates updates({int build = 10}) => AppUpdates(
    app: 'teacher',
    build: build,
    site: site,
    now: () => now,
    client: MockClient((r) async {
      asked.add(r.url);
      return answer();
    }),
  );

  test('a newer build of this app is offered, with its page', () async {
    final u = updates();
    await u.check();
    expect(
      asked.single,
      Uri.parse('https://mudarris.online/downloads/manifest.json'),
    );
    expect(u.offer, const AppUpdate(version: '1.0.1', required: false));
    expect(u.downloadPage, Uri.parse('https://mudarris.online/download'));
  });

  test('the same or an older build is not', () async {
    for (final b in [20, 19]) {
      answer = () => http.Response(list(build: b), 200);
      final u = updates(build: 20);
      await u.check();
      expect(u.offer, isNull);
    }
  });

  test(
    '«later» holds until the next version, but not for a required one',
    () async {
      final u = updates();
      await u.check();
      u.later();
      expect(u.offer, isNull);
      answer = () => http.Response(list(build: 30, version: '1.0.2'), 200);
      now = now.add(const Duration(hours: 13));
      await u.check();
      expect(u.offer?.version, '1.0.2');

      answer = () =>
          http.Response(list(build: 40, min: 40, version: '1.0.3'), 200);
      now = now.add(const Duration(hours: 13));
      await u.check();
      u.later();
      expect(u.offer, const AppUpdate(version: '1.0.3', required: true));
    },
  );

  test('it asks at most twice a day, and again soon after a failure', () async {
    final u = updates();
    answer = () => throw http.ClientException('offline');
    await u.check();
    expect(u.offer, isNull);
    answer = () => http.Response(list(), 200);
    await u.check();
    expect(u.offer, isNotNull);
    await u.check();
    expect(asked, hasLength(2));
  });

  test('no list, or one it cannot read, is nothing new', () async {
    for (final r in [
      http.Response('', 404),
      http.Response('<html>', 200),
      http.Response('{}', 200),
      http.Response(list(version: '1.0; drop'), 200),
      http.Response('{"teacher":{"version":"1.0.1","build":"20"}}', 200),
    ]) {
      answer = () => r;
      final u = updates();
      await u.check();
      expect(u.offer, isNull, reason: r.body);
    }
  });

  test('a development build never asks', () async {
    await updates(build: 0).check();
    expect(asked, isEmpty);
  });

  Future<List<Uri>> pump(WidgetTester tester, AppUpdates u) async {
    final opened = <Uri>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: MdTheme.light(),
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: AppUpdateScope(
            updates: u,
            open: opened.add,
            child: const Scaffold(body: Column(children: [AppUpdateNotice()])),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return opened;
  }

  testWidgets('the card opens the download page and closes', (tester) async {
    final opened = await pump(tester, updates());
    expect(find.text('فيه نسخة جديدة من التطبيق'), findsOneWidget);
    expect(find.textContaining('1.0.1'), findsOneWidget);
    await tester.tap(find.byKey(const Key('appUpdateOpen')));
    expect(opened, [Uri.parse('https://mudarris.online/download')]);
    await tester.tap(find.byKey(const Key('appUpdateLater')));
    await tester.pump();
    expect(find.byKey(const Key('appUpdate')), findsNothing);
  });

  testWidgets('a required update cannot be closed', (tester) async {
    answer = () => http.Response(list(min: 20), 200);
    await pump(tester, updates());
    expect(find.text('النسخة دي قديمة ولازم تتحدّث'), findsOneWidget);
    expect(find.byKey(const Key('appUpdateLater')), findsNothing);
  });

  testWidgets('nothing without a newer version, or without the scope', (
    tester,
  ) async {
    await pump(tester, updates(build: 20));
    expect(find.byKey(const Key('appUpdate')), findsNothing);
    await tester.pumpWidget(const AppUpdateNotice());
    expect(find.byType(MdCard), findsNothing);
  });
}
