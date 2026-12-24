import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/di.dart';
import '../../app/teacher_theme.dart';
import '../../core/async_body.dart';
import '../../core/labels.dart';
import '../../core/url_opener.dart';
import '../../data/family_read_repository.dart';
import '../../data/keyring_store.dart';
import '../shell/shell_cubit.dart';
import 'contact.dart';
import 'invoice_tile.dart';
import 'money_cubit.dart';
import 'pay_to_card.dart';
import 'payment_tile.dart';

/// The month the contact text is about: the OLDEST unpaid invoice (not
/// cancelled, something remaining) whose month is not after the server's
/// `today` month, whatever order the server lists them in. With none, the
/// server's `today` month. The device clock is never read.
String contactMonth(MoneyView m) {
  final current = m.today.length >= 7 ? m.today.substring(0, 7) : m.today;
  String? oldest;
  for (final i in m.invoices) {
    if (i.status == FamilyInvoiceStatus.cancelled) continue;
    if (i.remaining.piastres <= 0) continue;
    if (i.month.compareTo(current) > 0) continue;
    if (oldest == null || i.month.compareTo(oldest) < 0) oldest = i.month;
  }
  return monthNameOf(oldest ?? m.today);
}

/// `الحسابات`: the parent money view. Built only for a parent entry (the shell
/// and the router both gate it); any other scope renders nothing and requests
/// nothing.
class MoneyPage extends StatefulWidget {
  const MoneyPage({super.key, required this.entry});
  final KeyEntry entry;

  @override
  State<MoneyPage> createState() => _MoneyPageState();
}

class _MoneyPageState extends State<MoneyPage> {
  late final MoneyCubit _cubit;

  @override
  void initState() {
    super.initState();
    _cubit = MoneyCubit(
      reads: getIt<FamilyReadRepository>(),
      entryId: widget.entry.entryId,
      scope: widget.entry.scope,
      recheckScope: context.read<ShellCubit>().recheckScope,
    );
  }

  @override
  void dispose() {
    _cubit.close();
    super.dispose();
  }

  Future<void> _contact(MoneyView m, String phone) async {
    final url = waMeUrl(
      phone,
      contactText(widget.entry.studentName, contactMonth(m)),
    );
    if (url != null) await _open(url);
  }

  Future<void> _open(String url) async {
    final ok = await getIt<UrlOpener>().open(Uri.parse(url));
    if (!ok && mounted) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(const SnackBar(content: Text(moneyContactFailed)));
    }
  }

  @override
  Widget build(BuildContext context) {
    // Fail closed: nothing money-shaped for a non-parent entry.
    if (widget.entry.scope != FamilyScope.parent) return const SizedBox();
    final phone = context.select<ShellCubit, String?>(
      (s) => s.state.brand?.contactPhone,
    );
    return BlocBuilder<MoneyCubit, MoneyState>(
      bloc: _cubit,
      builder: (context, s) {
        final m = s.money;
        return AsyncBody(
          data: m == null
              ? null
              : _Loaded(
                  m,
                  onOpenLink: _open,
                  banner: s.error != null
                      ? StaleBanner(s.fetchedAt, error: homeRefreshFailed)
                      : null,
                  onContact: phone != null && waMeUrl(phone, '') != null
                      ? () => _contact(m, phone)
                      : null,
                ),
          loading: !s.loaded || s.refreshing || s.rechecking,
          band: 150,
          skeletons: const [120, 96, 96],
          onRefresh: _cubit.refresh,
        );
      },
    );
  }
}

class _Loaded extends StatelessWidget {
  const _Loaded(
    this.m, {
    required this.onOpenLink,
    this.banner,
    this.onContact,
  });
  final MoneyView m;
  final void Function(String link) onOpenLink;
  final Widget? banner;
  final VoidCallback? onContact;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final muted = MdType.caption.copyWith(color: c.textMuted);
    Widget heading(String t) => Padding(
      padding: const EdgeInsetsDirectional.only(
        top: MdSpace.s3,
        bottom: MdSpace.s2,
      ),
      child: Text(t, style: MdType.bodyStrong.copyWith(color: c.text)),
    );
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s6),
      children: [
        TeacherBand(
          child: Builder(
            builder: (context) {
              final on = MdColors.of(context).text;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    moneyOutstanding,
                    style: MdType.bodyS.copyWith(
                      color: on,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  AmountText(m.outstandingTotal, size: AmountSize.hero),
                  // As the server sent it, a negative one included.
                  if (m.creditBalance.piastres != 0) ...[
                    const SizedBox(height: MdSpace.s2),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            moneyCredit,
                            style: MdType.body.copyWith(color: on),
                          ),
                        ),
                        AmountText(m.creditBalance),
                      ],
                    ),
                    if (m.creditBalance.piastres > 0)
                      Text(
                        moneyCreditFor(m.classesLeft),
                        key: const Key('creditFor'),
                        style: MdType.bodyS.copyWith(color: on),
                      ),
                  ],
                  if (onContact != null) ...[
                    const SizedBox(height: MdSpace.s3),
                    MdButton(
                      key: const Key('contact-teacher'),
                      label: moneyContactTeacher,
                      onPressed: onContact,
                    ),
                  ],
                ],
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(
            MdSpace.s4,
            MdSpace.s2,
            MdSpace.s4,
            0,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ?banner,
              if (m.payTo case final payTo?) ...[
                heading(payToTitle),
                PayToCard(payTo, onOpen: onOpenLink),
              ],
              heading(moneyInvoicesTitle),
              if (m.invoices.isEmpty)
                Text(moneyNoInvoices, style: muted)
              else
                for (final i in m.invoices) InvoiceTile(i),
              heading(moneyPaymentsTitle),
              if (m.payments.isEmpty)
                Text(moneyNoPayments, style: muted)
              else
                for (final p in m.payments) PaymentTile(p),
            ],
          ),
        ),
      ],
    );
  }
}

/// The accounts tab body for a parent entry.
Widget moneyTab(KeyEntry entry) => MoneyPage(
  // A new scope is a new screen: the cubit is built for one scope.
  key: ValueKey('money/${entry.entryId}/${entry.scope.wire}'),
  entry: entry,
);
