import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../core/dates.dart';
import '../../core/labels.dart';
import '../classes/class_cards.dart';
import 'home_sections.dart';

/// The student home: the learning picture and a subscription reminder pill.
/// It takes no money type and renders no amount, ever (P4-4).
class StudentHomeView extends StatelessWidget {
  const StudentHomeView(this.home, {super.key, this.banner});

  final StudentHome home;

  /// Shown above the content (the stale-data notice).
  final Widget? banner;

  @override
  Widget build(BuildContext context) {
    final classes = HomeClasses.of(
      student: home.student,
      changes: home.classChanges,
      last: home.lastClass,
      today: home.today,
    );
    return HomeScroll(
      band: HomeBand(today: home.today, exam: home.latestExam),
      children: [
        ?banner,
        if (!classes.isEmpty) ClassesCard(classes),
        MonthCards(attendance: home.attendance, homework: home.homework),
        _SubscriptionCard(home.subscription),
        TeacherCard(teacher: home.teacher, student: home.student),
      ],
    );
  }
}

class _SubscriptionCard extends StatelessWidget {
  const _SubscriptionCard(this.sub);
  final Subscription sub;

  @override
  Widget build(BuildContext context) {
    final (label, tone) = switch (sub.state) {
      FamilySubscriptionState.overdue => (subOverdue, MdPillTone.warn),
      FamilySubscriptionState.due => (subDue, MdPillTone.caution),
      FamilySubscriptionState.paid => (subPaid, MdPillTone.ok),
      // `none` and anything unknown: nothing to remind about.
      _ => (null, MdPillTone.neutral),
    };
    if (label == null) return const SizedBox.shrink();
    final c = MdColors.of(context);
    final month = sub.month;
    return MdCard(
      child: Row(
        children: [
          const MdIconTile(
            Icons.account_balance_wallet_outlined,
            section: MdSection.money,
            size: 38,
          ),
          const SizedBox(width: MdSpace.s3),
          Expanded(
            child: Text(
              month == null
                  ? homeSubscription
                  : '$homeSubscription، ${monthYear(month)}',
              style: MdType.bodyStrong.copyWith(color: c.text),
            ),
          ),
          MdPill(key: const Key('subscription-pill'), label: label, tone: tone),
        ],
      ),
    );
  }
}
