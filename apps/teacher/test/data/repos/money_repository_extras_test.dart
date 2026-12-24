import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/repos/money_repository.dart';
import 'package:mudarris_teacher/data/sync/command_specs.dart';
import 'package:mudarris_teacher/data/sync/feed_applier.dart';

import '../../support/fake_profile.dart';
import '../sync/harness.dart';
import 'money_repository_test.dart' show invoiceJson;

const _month = '2026-12';

/// The named amounts (a booklet, a book) through the real outbox, the fake server and the feed.
void main() {
  late Harness h;
  late FeedApplier applier;
  late MoneyRepository repo;
  late String sid;

  setUp(() async {
    h = await Harness.create(specs: kCommandSpecs);
    applier = FeedApplier(db: h.db, api: h.api, outbox: h.outbox);
    repo = MoneyRepository(
      db: h.db,
      outbox: h.outbox,
      profile: FakeProfileAccess(profileJson()),
      now: () => h.fake.now,
    );
    sid = newId();
    h.fake.seedEntity('students', {'id': sid, 'name': 'سلمى'});
  });
  tearDown(() => h.db.close());

  Future<void> sync() async {
    await h.engine.flush();
    await applier.pullAll();
  }

  Future<InvoiceView> only() async => (await repo.invoices()).single;

  Future<String> add(String title, String amount) async => (await repo.addExtra(
    studentIds: [sid],
    month: _month,
    title: title,
    amount: amount,
  )).single;

  /// Title and amount of each, with `*` on one that waits.
  String named(InvoiceView v) => [
    for (final x in v.extras)
      '${x.title} ${x.amount.display()}${x.pending ? '*' : ''}',
  ].join('، ');

  test(
    'is on the invoice at once and is counted once after the pull',
    () async {
      h.fake.seedEntity('invoices', invoiceJson(sid, _month, net: '300.00'));
      await applier.pullAll();
      await add(' ملزمة الباب الأول ', '٦٠');
      var v = await only();
      expect(named(v), 'ملزمة الباب الأول 60*');
      expect((v.row.net.display(), v.displayNet.display()), ('300', '360'));
      expect(v.displayRemaining, const Money(36000));

      await sync();
      v = await only();
      expect(named(v), 'ملزمة الباب الأول 60');
      expect((v.row.net.display(), v.displayNet.display()), ('360', '360'));
      expect(v.displayRemaining, const Money(36000));
      expect(await h.db.query('invoice_adjustments'), hasLength(1));
    },
  );

  test(
    'taken off, it is out of the total before and after the server hears',
    () async {
      h.fake.seedEntity('invoices', invoiceJson(sid, _month, net: '300.00'));
      await applier.pullAll();
      final id = await add('كتاب', '100');
      await add('ملزمة', '60');
      await sync();
      expect(named(await only()), 'كتاب 100، ملزمة 60');

      await repo.removeExtra(id);
      var v = await only();
      expect(named(v), 'ملزمة 60');
      expect((v.row.net.display(), v.displayNet.display()), ('460', '360'));
      // A pull that comes before the answer does not bring it back.
      await applier.resetAndPull();
      v = await only();
      expect((named(v), v.displayNet.display()), ('ملزمة 60', '360'));

      await sync();
      v = await only();
      expect((v.row.net.display(), v.displayNet.display()), ('360', '360'));
      expect(named(v), 'ملزمة 60');
    },
  );

  test('added and taken off without the net, it was never there', () async {
    h.fake.seedEntity('invoices', invoiceJson(sid, _month, net: '300.00'));
    await applier.pullAll();
    await repo.removeExtra(await add('كتاب', '100'));
    var v = await only();
    expect((named(v), v.displayNet.display()), ('', '300'));
    await sync();
    v = await only();
    expect((named(v), v.displayNet.display()), ('', '300'));
    expect(await h.outbox.count(), 0);
  });

  test(
    'a month without an invoice shows the extra alone until it is made',
    () async {
      await applier.pullAll();
      await add('ملزمة', '60');
      var v = await only();
      expect((v.isPlaceholder, v.displayRemaining.display()), (true, '60'));
      await repo.collect(studentId: sid, month: _month, amount: '60');
      v = await only();
      expect((v.isPlaceholder, v.displayRemaining.display()), (true, '0'));
      await sync();
      v = await only();
      expect((v.isPlaceholder, named(v)), (false, 'ملزمة 60'));
    },
  );

  test('a paid invoice is not shown as paid while the extra waits', () async {
    h.fake.seedEntity('invoices', invoiceJson(sid, _month, net: '300.00'));
    h.fake.seedPayment(sid, _month, '300');
    await applier.pullAll();
    expect((await only()).displayStatus, InvoiceStatus.paid);
    await add('ملزمة', '60');
    final v = await only();
    expect(
      (v.row.status, v.displayStatus),
      (InvoiceStatus.paid, InvoiceStatus.partial),
    );
  });

  test('one refused by the server leaves nothing behind', () async {
    h.fake.seedEntity('invoices', invoiceJson(sid, _month, net: '300.00'));
    await applier.pullAll();
    await repo.cancelInvoice(studentId: sid, month: _month);
    await sync();
    await add('ملزمة', '60');
    expect((await h.engine.flush()).rejected, 1);
    await applier.resetAndPull();
    final v = await only();
    expect((named(v), v.displayNet.display()), ('', '300'));
  });

  test(
    'what cannot be an extra is refused before anything is queued',
    () async {
      Future<void> bad(
        String field, {
        String title = 'كتاب',
        String amount = '10',
        String month = _month,
      }) => expectLater(
        repo.addExtra(
          studentIds: [sid],
          month: month,
          title: title,
          amount: amount,
        ),
        throwsA(
          isA<CollectInputError>().having((e) => e.field, 'field', field),
        ),
      );
      await bad('title', title: '  ');
      await bad('title', title: 'x' * 61);
      await bad('amount', amount: '0');
      await bad('month', month: '2027-03');
      expect(await h.outbox.count(), 0);
    },
  );
}
