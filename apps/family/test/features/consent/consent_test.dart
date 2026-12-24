import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_api/testing.dart';
import 'package:mudarris_family/app/app.dart';
import 'package:mudarris_family/app/di.dart';
import 'package:mudarris_family/core/labels.dart';
import 'package:mudarris_family/data/child_groups.dart';
import 'package:mudarris_family/data/keyring_store.dart';
import 'package:mudarris_family/features/consent/consent_page.dart';

import '../../support/ffi_db_opener.dart';
import '../home/home_fixtures.dart';
import '../month/month_harness.dart' show settleMonth;

const _text = 'بصفتي ولي أمر الطالب، أوافق على أن يحتفظ المدرس ببيانات الطالب.';

void main() {
  late FakeFamilyApi fake;
  late List<String> codes;
  late String groupId;

  /// One child with two teachers, and the child's own code.
  setUp(() async {
    await resetDependencies();
    fake = FakeFamilyApi();
    codes = [
      for (final (scope, teacher) in [
        (FamilyScope.parent, 'أ. سامي'),
        (FamilyScope.parent, 'مس منى'),
        (FamilyScope.student, 'أ. سامي'),
      ])
        fake.issueCode(
          scope,
          studentId: 's1',
          studentName: 'عمر أحمد',
          tenantId: teacher,
          tenantName: teacher,
          bodies: {
            '/family/teacher': teacherJson(),
            '/family/home': scope == FamilyScope.parent
                ? parentHomeJson()
                : studentHomeJson(),
          },
        ),
    ];
  });
  tearDown(() async => resetDependencies());

  Future<void> open(WidgetTester t) async {
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(400, 1400);
    addTearDown(t.view.reset);
    await t.runAsync(() async {
      await configureDependencies(
        opener: FfiDbOpener(),
        secureKv: FakeSecureKv(),
        httpClient: fake.client,
        apiBaseUrl: 'https://mudarris.online/api',
        deviceName: () async => null,
      );
      for (final code in codes) {
        final e = await getIt<KeyringStore>().add(
          await getIt<FamilyApi>().redeem(code),
          code,
        );
        groupId = await getIt<ChildGroups>().assign(e);
      }
    });
    getIt<GoRouter>().go('/child/$groupId');
    await t.pumpWidget(FamilyApp(router: getIt<GoRouter>()));
    await settleMonth(t);
  }

  Iterable<FakeFamilyRequest> sent(String method) => fake.requests.where(
    (r) => r.path == '/family/consent' && r.method == method,
  );
  final page = find.byType(ConsentPage);

  /// The switch is the platform's: it asks for both teachers, and the second one has his answer.
  void askForTheFirst() => fake
    ..askConsent(codes[0], text: _text)
    ..askConsent(codes[1], text: _text, given: true);
  Future<void> press(WidgetTester t, String key) async {
    await t.tap(find.byKey(Key(key)));
    await settleMonth(t);
  }

  Future<void> name(WidgetTester t, String v) => t.enterText(
    find.descendant(
      of: find.byKey(const Key('guardianName')),
      matching: find.byType(TextField),
    ),
    v,
  );

  testWidgets('nobody is asked: one question to the server, and no page', (
    t,
  ) async {
    await open(t);
    expect(page, findsNothing);
    expect(sent('GET'), hasLength(1));
  });

  testWidgets('one yes covers every teacher it is missing for', (t) async {
    fake
      ..askConsent(codes[0], version: 2, text: _text)
      ..askConsent(codes[1], version: 2, text: _text);
    await open(t);
    expect(page, findsOneWidget);
    expect(find.text('عمر أحمد، مع أ. سامي'), findsOneWidget);
    expect(find.text('عمر أحمد، مع مس منى'), findsOneWidget);
    expect(find.text(_text), findsOneWidget);

    await press(t, 'consentYes');
    expect(find.text(consentNameMissing), findsOneWidget);
    expect(find.text(consentTickMissing), findsOneWidget);
    expect(sent('POST'), isEmpty);
    await name(t, '  أحمد   حسن ');
    await press(t, 'agree');
    await press(t, 'consentYes');
    expect(
      [for (final r in sent('POST')) jsonDecode(r.body!)],
      [
        {'version': 2, 'guardianName': 'أحمد حسن'},
        {'version': 2, 'guardianName': 'أحمد حسن'},
      ],
    );
    expect(page, findsNothing);
    expect(find.text(consentDone), findsOneWidget);
  });

  testWidgets('who agreed for one teacher is asked about the other only', (
    t,
  ) async {
    askForTheFirst();
    await open(t);
    expect(find.text('عمر أحمد، مع أ. سامي'), findsOneWidget);
    expect(find.text('عمر أحمد، مع مس منى'), findsNothing);
  });

  testWidgets('«مش دلوقتي» holds until the app is opened again', (t) async {
    askForTheFirst();
    await open(t);
    await press(t, 'consentLater');
    expect(page, findsNothing);
    expect(sent('POST'), isEmpty);
    // The same run: another way into the child does not ask again.
    getIt<GoRouter>().go('/settings');
    await settleMonth(t);
    getIt<GoRouter>().go('/child/$groupId');
    await settleMonth(t);
    expect(page, findsNothing);
  });

  testWidgets('another text meanwhile is read again before the yes', (t) async {
    askForTheFirst();
    await open(t);
    await name(t, 'أحمد حسن');
    await press(t, 'agree');
    fake.askConsent(codes[0], version: 2, text: '$_text وله أن يسحبها.');
    await press(t, 'consentYes');
    expect(find.text(consentChanged), findsOneWidget);
    expect(find.text('$_text وله أن يسحبها.'), findsOneWidget);
    expect(
      t.widget<CheckboxListTile>(find.byKey(const Key('agree'))).value,
      isFalse,
    );
    await press(t, 'agree');
    await press(t, 'consentYes');
    expect(jsonDecode(sent('POST').last.body!), containsPair('version', 2));
    expect(page, findsNothing);
  });

  testWidgets('a failure keeps the page, his name and his tick', (t) async {
    askForTheFirst();
    await open(t);
    await name(t, 'أحمد حسن');
    await press(t, 'agree');
    fake.force('/family/consent', 500, times: 1);
    await press(t, 'consentYes');
    expect(find.text(consentFailed), findsOneWidget);
    expect(find.text('أحمد حسن'), findsOneWidget);
    await press(t, 'consentYes');
    expect(page, findsNothing);
  });
}
