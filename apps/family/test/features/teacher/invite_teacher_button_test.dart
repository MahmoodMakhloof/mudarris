import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_family/app/app.dart';
import 'package:mudarris_family/app/di.dart';
import 'package:mudarris_family/core/labels.dart';
import 'package:mudarris_family/core/url_opener.dart';

import '../home/home_fixtures.dart';
import '../month/month_harness.dart';

class _Opener implements UrlOpener {
  final opened = <Uri>[];
  @override
  Future<bool> open(Uri uri) async {
    opened.add(uri);
    return true;
  }
}

const _text =
    'عايز تجرّب مدرِس؟ سجّل من هنا https://mudarris.online/join?ref=fam_abc';

Future<(MonthHarness, _Opener)> _open(
  WidgetTester t, {
  FamilyScope scope = FamilyScope.parent,
  Map<String, Object?>? teacher,
}) async {
  t.view.physicalSize = const Size(800, 3000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final h = await bootMonth(
    t,
    serverScope: scope,
    bodies: {
      '/family/teacher': teacher ?? teacherJson(),
      '/family/invite-link': {
        'text': _text,
        'url': 'https://mudarris.online/join?ref=fam_abc',
      },
    },
  );
  final opener = _Opener();
  getIt
    ..unregister<UrlOpener>()
    ..registerSingleton<UrlOpener>(opener);
  await t.pumpWidget(FamilyApp(router: h.router));
  h.router.go('/child/${h.groupId}/teacher');
  await settleMonth(t);
  return (h, opener);
}

int _fetches(MonthHarness h) =>
    h.fake.requests.where((r) => r.path == '/family/invite-link').length;

void main() {
  setUp(() async => resetDependencies());
  tearDown(() async => resetDependencies());

  final button = find.byKey(const Key('invite-teacher'));

  testWidgets('tap fetches once and opens wa.me with the encoded text', (
    t,
  ) async {
    final (h, opener) = await _open(t);
    await t.tap(button);
    await settleMonth(t);
    expect(opener.opened, hasLength(1));
    final u = opener.opened.single;
    expect(u.toString(), startsWith('https://wa.me/?text=%'));
    expect(u.queryParameters['text'], _text);
    expect(u.toString(), contains('mudarris.online%2Fjoin%3Fref%3Dfam_'));
    expect(_fetches(h), 1);
    // A second tap uses the cache.
    await t.tap(button);
    await settleMonth(t);
    expect(opener.opened, hasLength(2));
    expect(_fetches(h), 1);
  });

  testWidgets('offline without a cache shows a snackbar, no crash', (t) async {
    final (h, opener) = await _open(t);
    h.fake.force('/family/invite-link', 500);
    await t.tap(button);
    await settleMonth(t);
    expect(find.text(inviteTeacherFailed), findsOneWidget);
    expect(opener.opened, isEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets('a student-scope device never sees the button', (t) async {
    final (h, _) = await _open(t, scope: FamilyScope.student);
    expect(find.text('نتعلم بشغف'), findsOneWidget);
    expect(button, findsNothing);
    expect(_fetches(h), 0);
  });

  testWidgets('a suspended teacher page shows no billing wording', (t) async {
    await _open(
      t,
      teacher: {
        ...teacherJson(),
        'subscriptionStatus': 'suspended',
        'status': 'suspended',
      },
    );
    expect(button, findsOneWidget);
    final bad = RegExp(
      'اشتراك|دفع|متوقف|billing|suspended',
      caseSensitive: false,
    );
    final texts = t
        .widgetList<Text>(find.byType(Text))
        .map((w) => w.data ?? w.textSpan?.toPlainText() ?? '');
    expect(texts.where(bad.hasMatch), isEmpty);
  });
}
