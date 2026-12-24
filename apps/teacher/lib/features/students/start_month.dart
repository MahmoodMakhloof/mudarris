import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../core/day_label.dart';
import '../../core/pick_sheets.dart';
import '../../core/tenant_clock.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/profile_repository.dart';
import '../money/money_labels.dart';
import '../settings/settings_widgets.dart';

/// What a new student's fees begin with: this month in full, half of it, or the next one.
enum StartMonth { whole, half, next }

/// The choices on a given day. The answer travels as the student's join date: the server bills from its month on, and half of that
/// month when he joined on the half-month day or later (docs/SYNC_PROTOCOL.md, `student.create`).
class StartMonths {
  const StartMonths({required this.today, required this.halfFrom});

  /// Null while the profile, which holds the zone and the rules, is not on the phone.
  static Future<StartMonths?> load(ProfileAccess? profile) async {
    try {
      final row = await profile?.watch().first;
      if (row == null) return null;
      return StartMonths(
        today: tenantToday(row.timezone),
        halfFrom: row.billing.halfMonthThreshold,
      );
    } on Object {
      return null;
    }
  }

  /// `YYYY-MM-DD`, the teacher's day.
  final String today;
  final int halfFrom;

  String get month => today.substring(0, 7);
  bool get pastHalf => int.parse(today.substring(8)) >= halfFrom;

  /// Half a month is a choice once its middle has passed.
  List<StartMonth> get choices => [
    StartMonth.whole,
    if (pastHalf) StartMonth.half,
    StartMonth.next,
  ];

  /// One new student: what the server does by itself.
  StartMonth get forNew => pastHalf ? StartMonth.half : StartMonth.whole;

  /// A pasted list is mostly students he already teaches: late in the month, theirs was settled on paper.
  StartMonth get forList => pastHalf ? StartMonth.next : StartMonth.whole;

  /// Null for today, which is what the server takes when nothing is sent.
  String? joinDate(StartMonth s) => switch (s) {
    StartMonth.whole => pastHalf ? '$month-01' : null,
    StartMonth.half => null,
    StartMonth.next => '${shiftMonth(month, 1)}-01',
  };
}

/// «المصروفات تبدأ من»: a cell for each choice, and under them what the chosen one means in money.
class StartMonthField extends StatelessWidget {
  const StartMonthField({
    super.key,
    required this.months,
    required this.value,
    required this.onChanged,
    this.price,
    this.many = false,
  });

  /// Whether the students of [group] have a month to start with: they pay by the month. An assistant who may not see the
  /// price is asked all the same.
  static bool asksFor(GroupRow? group) =>
      group != null &&
      group.billingMode == BillingMode.monthly &&
      group.pricePerMonth?.piastres != 0;

  final StartMonths months;
  final StartMonth value;
  final ValueChanged<StartMonth> onChanged;

  /// The month's price, when it is the same for everybody here.
  final Money? price;

  /// A whole list is added.
  final bool many;

  @override
  Widget build(BuildContext context) {
    final now = _name(months.month);
    final next = _name(shiftMonth(months.month, 1));
    final p = price;
    final who = many ? 'على كل طالب' : 'عليه';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('المصروفات تبدأ من'),
        const SizedBox(height: MdSpace.s2),
        Row(
          children: [
            for (final s in months.choices) ...[
              if (s != StartMonth.whole) const SizedBox(width: MdSpace.s2),
              Expanded(
                child: PickCell(
                  key: Key('start:${s.name}'),
                  label: switch (s) {
                    StartMonth.whole => now,
                    StartMonth.half => 'نص $now',
                    StartMonth.next => next,
                  },
                  section: MdSection.money,
                  selected: value == s,
                  onTap: () => onChanged(s),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 6),
        Text(
          switch (value) {
            StartMonth.whole when p != null => '$who ${egp(p)} عن $now.',
            StartMonth.whole => '$now بيتحسب كامل.',
            StartMonth.half when p != null =>
              '$who ${egp(Money((p.piastres + 1) ~/ 2))} عن نص $now.',
            StartMonth.half => '$now بيتحسب نصه.',
            StartMonth.next => '$now مش هيتحسب.',
          },
          key: const Key('startNote'),
          style: MdType.bodyS.copyWith(color: MdColors.of(context).textMuted),
        ),
      ],
    );
  }

  static String _name(String month) =>
      kMonthsAr[int.parse(month.substring(5)) - 1];
}

/// The group with [id] in [groups].
GroupRow? groupOf(Iterable<GroupEntry> groups, String? id) {
  for (final g in groups) {
    if (g.group.id == id) return g.group;
  }
  return null;
}
