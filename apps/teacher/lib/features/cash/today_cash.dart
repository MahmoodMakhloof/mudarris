import 'package:flutter/material.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../core/count_label.dart';
import '../../data/repos/cash_repository.dart';
import '../../data/repos/money_repository.dart' show kViewPayments;
import '../money/money_labels.dart';
import '../money/money_report_page.dart' show kViewReports;
import 'cash_sums.dart';

/// Today's drawer in one row over the month's invoices: what the teacher asks for at the end of a day.
class TodayCash extends StatefulWidget {
  const TodayCash({super.key, required this.cash, required this.onOpen});

  final CashAccess cash;
  final VoidCallback onOpen;

  /// Whether the signed-in user may see it: the reports, and the payments they are made of.
  static bool isFor(BuildContext context) =>
      context.can(kViewReports) && context.can(kViewPayments);

  @override
  State<TodayCash> createState() => _TodayCashState();
}

class _TodayCashState extends State<TodayCash> {
  Stream<List<CashEntry>>? _stream;

  @override
  void initState() {
    super.initState();
    widget.cash.today().then((t) {
      if (mounted) setState(() => _stream = widget.cash.watch(t, t));
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context).paper;
    return StreamBuilder<List<CashEntry>>(
      stream: _stream,
      builder: (context, snap) {
        final list = snap.data;
        final s = CashSums(list ?? const [], const []);
        return MdListRow(
          key: const Key('todayCash'),
          title: 'تحصيل النهارده',
          subtitle: list == null
              ? null
              : s.payers == 0
              ? 'لسه محدش دفع النهارده'
              : 'من ${studentsAr(s.payers)}',
          leading: const MdIconTile(
            Icons.point_of_sale_outlined,
            section: MdSection.money,
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (list != null)
                Text(
                  egp(s.taken),
                  style: MdType.titleL.copyWith(color: c.text),
                ),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right_rounded, color: c.textMuted),
            ],
          ),
          onTap: widget.onOpen,
        );
      },
    );
  }
}
