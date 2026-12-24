import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../core/day_label.dart';
import '../../core/tenant_clock.dart';
import '../../data/repos/profile_repository.dart';
import '../settings/settings_widgets.dart' show kManageSettings;

/// When the server makes the invoices of a month: on the teacher's bill day.
class BillDays {
  const BillDays({required this.today, required this.billDay});

  /// `YYYY-MM-DD`, the teacher's day.
  final String today;
  final int billDay;

  /// The day the invoices of [month] come out, while it is ahead; null once it has come.
  String? comesOn(String month) {
    final day = '$month-${'$billDay'.padLeft(2, '0')}';
    return day.compareTo(today) > 0 ? day : null;
  }
}

/// Follows the profile for a page of invoices. [days] stays null for who charges by the class: those invoices follow the attendance.
mixin FollowsBillDays<T extends StatefulWidget> on State<T> {
  BillDays? days;
  StreamSubscription<TeacherProfileRow?>? _rules;

  void followBillDays(ProfileAccess? profile) {
    _rules = profile?.watch().listen((row) {
      if (row == null || !mounted) return;
      setState(
        () => days = row.billing.mode == BillingMode.monthly
            ? BillDays(
                today: tenantToday(row.timezone),
                billDay: row.billing.billDay,
              )
            : null,
      );
    }, onError: (Object _) {});
  }

  @override
  void dispose() {
    _rules?.cancel();
    super.dispose();
  }
}

/// Nothing was billed for the month yet: said, so a page without debts is not read as «everybody paid».
class InvoicesAhead extends StatelessWidget {
  const InvoicesAhead({
    super.key,
    required this.comesOn,
    this.empty = false,
    this.hint,
    this.onOpenRules,
  });

  /// `YYYY-MM-DD`, from [BillDays.comesOn].
  final String comesOn;

  /// It stands for the whole list; otherwise it is a line above what is there.
  final bool empty;

  /// What can be done meanwhile.
  final String? hint;

  /// Opens the billing rules, where the day is (null, or without `manage_settings`: not offered).
  final VoidCallback? onOpenRules;

  @override
  Widget build(BuildContext context) {
    final month = kMonthsAr[int.parse(comesOn.substring(5, 7)) - 1];
    final title = 'فواتير $month لسه مانزلتش';
    final body = ['بتنزل لوحدها يوم ${shortDayAr(comesOn)}.', ?hint].join(' ');
    final change = onOpenRules != null && context.can(kManageSettings)
        ? MdButton(
            key: const Key('changeBillDay'),
            label: 'غيّر اليوم',
            kind: MdButtonKind.ghost,
            dense: true,
            onPressed: onOpenRules,
          )
        : null;
    return empty
        ? MdEmptyState(
            icon: Icons.event_outlined,
            title: title,
            body: body,
            action: change,
          )
        : Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 16, 0),
            child: MdListGroup(
              children: [
                MdListRow(
                  title: title,
                  subtitle: body,
                  leading: const MdIconTile(
                    Icons.event_outlined,
                    section: MdSection.money,
                  ),
                  trailing: change,
                ),
              ],
            ),
          );
  }
}
