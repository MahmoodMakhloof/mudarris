import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_family/app/app.dart';
import 'package:mudarris_family/app/di.dart';
import 'package:mudarris_family/core/labels.dart';
import 'package:mudarris_family/core/url_opener.dart';
import 'package:mudarris_family/data/keyring_store.dart';
import 'package:mudarris_family/features/money/contact.dart';
import 'package:mudarris_family/features/money/money_page.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../home/home_fixtures.dart';
import '../month/month_harness.dart';

const _path = '/family/money';

class FakeUrlOpener implements UrlOpener {
  final opened = <Uri>[];
  @override
  Future<bool> open(Uri uri) async {
    opened.add(uri);
    return true;
  }
}

Map<String, Object?> _inv(
  String id,
  String month, {
  String status = 'pending',
  String net = '300.00',
  String paid = '0.00',
  String remaining = '300.00',
  String? cancelReason,
  List<(String, String)> extras = const [],
}) => {
  'id': id,
  'month': month,
  'status': status,
  'mode': 'monthly',
  'sessionCount': null,
  'gross': net,
  'discount': '0.00',
  'adjustmentsTotal': '0.00',
  'extras': [
    for (final (title, amount) in extras) {'title': title, 'amount': amount},
  ],
  'net': net,
  'paid': paid,
  'remaining': remaining,
  'dueOn': '2026-12-31',
  'payBy': '2027-01-05',
  'cancelReason': cancelReason,
};

Map<String, Object?> _pay(
  String id,
  String kind,
  String? month,
  String amount,
  String? method,
) => {
  'id': id,
  'kind': kind,
  'month': month,
  'amount': amount,
  'method': method,
  'paidOn': '2026-12-03',
};

Map<String, Object?> _money({
  String credit = '0.00',
  int? classesLeft,
  String outstanding = '888.88',
  List<Map<String, Object?>>? invoices,
  List<Map<String, Object?>>? payments,
}) => {
  'today': '2026-12-10',
  'creditBalance': credit,
  'classesLeft': classesLeft,
  'outstandingTotal': outstanding,
  'invoices':
      invoices ??
      [
        _inv(
          'i1',
          '2026-12',
          status: 'partial',
          paid: '100.00',
          remaining: '200.00',
        ),
        _inv(
          'i2',
          '2026-11',
          status: 'paid',
          paid: '300.00',
          remaining: '0.00',
        ),
      ],
  'payments':
      payments ?? [_pay('p1', 'payment', '2026-12', '100.00', 'instapay')],
};

Future<(MonthHarness, FakeUrlOpener)> _open(
  WidgetTester t, {
  FamilyScope scope = FamilyScope.parent,
  Map<String, Object?>? money,
  String? phone = '01012345678',
  bool openTab_ = true,
}) async {
  t.view.physicalSize = const Size(800, 4000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final h = await bootMonth(
    t,
    serverScope: scope,
    bodies: {
      _path: money ?? _money(),
      '/family/teacher': {...teacherJson(), 'contactPhone': phone},
    },
  );
  final opener = FakeUrlOpener();
  getIt
    ..unregister<UrlOpener>()
    ..registerSingleton<UrlOpener>(opener);
  if (openTab_) await openTab(t, h, tabAccounts);
  return (h, opener);
}

/// What was copied since the test began.
List<String> _clipboard(WidgetTester t) {
  final copied = <String>[];
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    },
  );
  addTearDown(
    () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  return copied;
}

void main() {
  setUp(() async => resetDependencies());
  tearDown(() async => resetDependencies());

  group('wa.me', () {
    test('Egyptian E.164: 01012345678 -> 201012345678', () {
      expect(
        waMeUrl(
          '01012345678',
          'مرحبا',
        )!.startsWith('https://wa.me/201012345678?text='),
        isTrue,
      );
    });
    test('other spellings of the same number', () {
      for (final p in [
        '+201012345678',
        '00201012345678',
        '201012345678',
        '010 1234 5678',
        '010-1234-5678',
      ]) {
        expect(waMeUrl(p, 'x'), 'https://wa.me/201012345678?text=x', reason: p);
      }
    });
    test('null, empty or junk phone gives no url', () {
      expect(waMeUrl(null, 'x'), isNull);
      expect(waMeUrl('', 'x'), isNull);
      expect(waMeUrl('abc', 'x'), isNull);
      expect(waMeUrl('0101', 'x'), isNull);
    });
    test('the Arabic text is URL-encoded', () {
      final t = contactText('عمر أحمد', 'ديسمبر');
      expect(t, 'استفسار عن حساب عمر أحمد لشهر ديسمبر');
      final u = waMeUrl('01012345678', t)!;
      expect(u.contains(' '), isFalse);
      expect(u.contains('عمر'), isFalse);
      expect(
        Uri.parse(u).queryParameters['text'],
        t,
        reason: 'decodes back to the text',
      );
    });
  });

  testWidgets(
    'where to transfer: a number and an address are copied, a link is opened',
    (t) async {
      final copied = _clipboard(t);
      final (_, opener) = await _open(
        t,
        money: {
          ..._money(),
          'payTo': {'wallet': '01012345678', 'instapay': 'sami@instapay'},
        },
      );
      expect(find.text('01012345678'), findsOneWidget);
      await t.tap(find.byKey(const Key('payWallet')));
      await t.tap(find.byKey(const Key('payInstapay')));
      await t.pump();
      expect(copied, ['01012345678', 'sami@instapay']);
      expect(opener.opened, isEmpty);
    },
  );

  testWidgets('an InstaPay link is opened, and nothing is shown without any', (
    t,
  ) async {
    final (_, opener) = await _open(
      t,
      money: {
        ..._money(),
        'payTo': {
          'wallet': null,
          'instapay': 'https://ipn.eg/S/sami/instapay/3AbC',
        },
      },
    );
    expect(find.byKey(const Key('payWallet')), findsNothing);
    await t.tap(find.text(payToOpen));
    await t.pump();
    expect(
      opener.opened.single.toString(),
      'https://ipn.eg/S/sami/instapay/3AbC',
    );
  });

  testWidgets('parent: summary, invoices and payments from the server', (
    t,
  ) async {
    await _open(t);
    expect(find.text('888.88 ج.م'), findsOneWidget);
    final hero = t.widget<AmountText>(
      find.byWidgetPredicate(
        (w) => w is AmountText && w.size == AmountSize.hero,
      ),
    );
    expect(hero.m, Money.parse('888.88'));
    // Months come from the server strings, Arabic names, Western digits.
    expect(find.text('ديسمبر 2026'), findsWidgets);
    expect(find.text('نوفمبر 2026'), findsOneWidget);
    expect(find.text(invoicePartial), findsOneWidget);
    expect(find.text(invoicePaid), findsOneWidget);
    expect(find.text('100 ج.م'), findsWidgets); // paid
    expect(find.text('300 ج.م'), findsWidgets); // net
    expect(find.text('200 ج.م'), findsOneWidget); // remaining
    // The last day to pay, on the month that still has something to pay.
    expect(find.textContaining('5 يناير 2027'), findsOneWidget);
    expect(find.text(methodInstapay), findsOneWidget);
    expect(find.text(paymentKindPayment), findsOneWidget);
  });

  testWidgets('an invoice with a booklet on it says what it is made of', (
    t,
  ) async {
    await _open(
      t,
      money: _money(
        invoices: [
          _inv(
            'x1',
            '2026-12',
            net: '440.00',
            remaining: '440.00',
            extras: [('ملزمة الباب الأول', '60.00'), ('كتاب', '100.00')],
          ),
          _inv('x2', '2026-11', status: 'overdue'),
        ],
      ),
    );
    Finder of(String id, String text) => find.descendant(
      of: find.byKey(Key('invoice-$id')),
      matching: find.text(text),
    );
    // 440 without the 60 and the 100, whatever discount is in it.
    expect(of('x1', moneyMonthPart), findsOneWidget);
    expect(of('x1', '280 ج.م'), findsOneWidget);
    expect(of('x1', 'ملزمة الباب الأول'), findsOneWidget);
    expect(of('x1', '60 ج.م'), findsOneWidget);
    expect(of('x1', '100 ج.م'), findsOneWidget);
    expect(of('x2', moneyMonthPart), findsNothing);
  });

  testWidgets('a negative credit balance is shown as is', (t) async {
    await _open(t, money: _money(credit: '-50.00'));
    expect(find.text(AmountText.label(Money.parse('-50.00'))), findsOneWidget);
    expect(find.byKey(const Key('creditFor')), findsNothing);
  });

  testWidgets('money paid ahead says what it covers; none is not a line', (
    t,
  ) async {
    await _open(t, money: _money());
    expect(find.text(moneyCredit), findsNothing);
  });

  for (final (left, says) in const [
    (null, 'هيتخصم لوحده من الشهر الجاي'),
    (1, 'يكفّي الحصة الجاية'),
    (2, 'يكفّي حصتين'),
    (5, 'يكفّي 5 حصص'),
    (12, 'يكفّي 12 حصة'),
  ]) {
    testWidgets('paid ahead, $left classes: «$says»', (t) async {
      await _open(
        t,
        money: _money(credit: '250.00', classesLeft: left),
      );
      expect(find.text(moneyCredit), findsOneWidget);
      expect(find.text(says), findsOneWidget);
    });
  }

  testWidgets('cancelled invoices are muted with their Arabic reason', (
    t,
  ) async {
    await _open(
      t,
      money: _money(
        invoices: [
          _inv('c1', '2026-09', status: 'cancelled', cancelReason: 'manual'),
          _inv('c2', '2026-08', status: 'cancelled', cancelReason: 'holiday'),
          _inv(
            'c3',
            '2026-07',
            status: 'cancelled',
            cancelReason: 'no_sessions',
          ),
        ],
      ),
    );
    expect(find.text('ألغاها المدرس'), findsOneWidget);
    expect(find.text('إجازة'), findsOneWidget);
    expect(find.text('مفيش حصص'), findsOneWidget);
    expect(find.byKey(const Key('invoice-cancelled-c1')), findsOneWidget);
    // Muted by colour (contrast), never by Opacity.
    expect(
      find.descendant(
        of: find.byKey(const Key('invoice-cancelled-c1')),
        matching: find.byType(Opacity),
      ),
      findsNothing,
    );
  });

  testWidgets(
    'payment kinds and methods; refund with null month shows a dash',
    (t) async {
      await _open(
        t,
        money: _money(
          payments: [
            _pay('p1', 'payment', '2026-12', '100.00', 'cash'),
            _pay('p2', 'credit_applied', '2026-11', '50.00', null),
            _pay('p3', 'refund', null, '25.00', 'wallet'),
            _pay('p4', 'payment', '2026-10', '10.00', 'other'),
          ],
        ),
      );
      expect(find.text('استرداد'), findsOneWidget);
      expect(find.text('—'), findsOneWidget);
      expect(find.text('نقدي'), findsOneWidget);
      expect(find.text('محفظة'), findsOneWidget);
      expect(find.text('أخرى'), findsOneWidget);
      expect(find.text(paymentKindCredit), findsOneWidget);
      final refund = find.byKey(const Key('payment-p3'));
      expect(
        find.descendant(of: refund, matching: find.text('—')),
        findsOneWidget,
      );
    },
  );

  testWidgets('contact button opens wa.me with the server month', (t) async {
    final (_, opener) = await _open(t);
    await t.tap(find.byKey(const Key('contact-teacher')));
    await t.pump();
    expect(opener.opened, hasLength(1));
    final u = opener.opened.single;
    expect(u.host, 'wa.me');
    expect(u.path, '/201012345678');
    expect(u.queryParameters['text'], 'استفسار عن حساب عمر أحمد لشهر ديسمبر');
    expect(u.toString().contains(' '), isFalse);
  });

  testWidgets('contact button is hidden without a phone', (t) async {
    await _open(t, phone: null);
    expect(find.byKey(const Key('contact-teacher')), findsNothing);
  });

  testWidgets('student: /money redirects home and no money request is made', (
    t,
  ) async {
    final (h, _) = await _open(t, scope: FamilyScope.student, openTab_: false);
    await t.pumpWidget(FamilyApp(router: h.router));
    h.router.go('/child/${h.groupId}/money');
    await settleMonth(t);
    expect(
      h.router.routeInformationProvider.value.uri.path,
      '/child/${h.groupId}',
    );
    expect(find.byType(MoneyPage), findsNothing);
    expect(find.text(tabAccounts), findsNothing);
    expect(h.paths('/family/money'), isEmpty);
  });

  testWidgets('parent: /money opens the accounts tab', (t) async {
    final (h, _) = await _open(t, openTab_: false);
    await t.pumpWidget(FamilyApp(router: h.router));
    h.router.go('/child/${h.groupId}/money');
    await settleMonth(t);
    expect(find.byType(MoneyPage), findsOneWidget);
    expect(find.text('888.88 ج.م'), findsOneWidget);
  });

  testWidgets('a student entry is never given a money page', (t) async {
    final (h, _) = await _open(t, scope: FamilyScope.student, openTab_: false);
    await t.pumpWidget(FamilyApp(router: h.router));
    h.router.go('/child/${h.groupId}');
    await settleMonth(t);
    expect(
      (await t.runAsync(() => getIt<KeyringStore>().entries()))!.single.scope,
      FamilyScope.student,
    );
    expect(find.byType(MoneyPage), findsNothing);
    expect(find.text('ج.م'), findsNothing);
    expect(h.paths('/family/money'), isEmpty);
  });

  testWidgets('P4-15d: undecodable body rechecks once, keeps key, no loop', (
    t,
  ) async {
    final h = (await _open(t, money: {'garbage': true})).$1;
    expect(h.fake.requests.where((r) => r.path == '/family/me'), hasLength(1));
    expect(find.text(homeLoadFailed), findsOneWidget);
    expect(find.text(homeRetry), findsOneWidget);
    expect(
      (await t.runAsync(() => getIt<KeyringStore>().entries()))!,
      hasLength(1),
    );
  });

  testWidgets('P4-403: a 403 on /family/money rechecks once, keeps the key', (
    t,
  ) async {
    final (h, _) = await _open(t, openTab_: false);
    h.fake.force(_path, 403);
    await openTab(t, h, tabAccounts);
    await settleMonth(t);
    expect(h.fake.requests.where((r) => r.path == '/family/me'), hasLength(1));
    expect(
      (await t.runAsync(() => getIt<KeyringStore>().entries()))!,
      hasLength(1),
    );
    expect(find.text(homeRetry), findsOneWidget);
  });

  test('money files read no device clock, use no raw colours', () {
    for (final f in Directory('lib/features/money').listSync()) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      final s = f.readAsStringSync();
      expect(s.contains('DateTime.now'), isFalse, reason: f.path);
      expect(s.contains('Color(0x'), isFalse, reason: f.path);
    }
  });
}
