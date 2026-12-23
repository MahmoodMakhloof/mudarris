import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../money/money_labels.dart';
import 'billing_labels.dart';

/// The plans the comparison sheet lists: the server's, or when they could not be loaded
/// (offline) just the current plan from the cached summary limits.
class PlanChoice {
  const PlanChoice({
    required this.code,
    required this.name,
    required this.maxStudents,
    required this.maxAssistants,
    this.priceMonth,
    this.priceYear,
    this.recommended = false,
  });

  factory PlanChoice.fromInfo(PlanInfo p) => PlanChoice(
    code: p.code,
    name: p.nameAr,
    maxStudents: p.maxStudents,
    maxAssistants: p.maxAssistants,
    priceMonth: p.priceMonth,
    priceYear: p.priceYear,
    recommended: p.recommended,
  );

  final String code;
  final String name;
  final int? maxStudents;
  final int maxAssistants;
  final Money? priceMonth;
  final Money? priceYear;
  final bool recommended;
}

/// The plan list for the sheet (see [PlanChoice]).
List<PlanChoice> planChoices(List<PlanInfo>? plans, BillingSummary? cached) {
  if (plans != null && plans.isNotEmpty) {
    return [for (final p in plans) PlanChoice.fromInfo(p)];
  }
  if (cached == null) return const [];
  return [
    PlanChoice(
      code: cached.planCode,
      name: cached.planName,
      maxStudents: cached.maxStudents,
      maxAssistants: cached.maxAssistants,
    ),
  ];
}

/// `شهرين هدية`: the free months of paying for a year, when every plan gives the same (the
/// platform admin sets both prices of each); null otherwise.
String? yearlyGiftAr(List<PlanChoice> plans) {
  final months = {
    for (final p in plans)
      if ((p.priceMonth, p.priceYear) case (final m?, final y?))
        y.piastres % m.piastres == 0 ? 12 - y.piastres ~/ m.piastres : 0,
  };
  return switch (months.length == 1 ? months.single : 0) {
    0 => null,
    1 => 'شهر هدية',
    2 => 'شهرين هدية',
    final n => '$n ${n <= 10 ? 'شهور' : 'شهر'} هدية',
  };
}

/// Opens the plan comparison. [onPick] gets the chosen plan code and interval
/// (`month` | `year`); the sheet is closed first. A null [onPick] is a status-only
/// comparison (no buttons).
Future<void> showPlansSheet(
  BuildContext context, {
  required List<PlanChoice> plans,
  required String? currentPlan,
  SubStatus status = SubStatus.unknown,
  String? currentInterval,
  void Function(String planCode, String interval)? onPick,
}) => showModalBottomSheet<void>(
  context: context,
  backgroundColor: MdColors.of(context).surfaceRaised,
  barrierColor: MdColors.of(context).scrim,
  isScrollControlled: true,
  builder: (sheetContext) => PlansSheet(
    plans: plans,
    currentPlan: currentPlan,
    status: status,
    currentInterval: currentInterval,
    onPick: onPick == null
        ? null
        : (code, interval) {
            Navigator.of(sheetContext).pop();
            onPick(code, interval);
          },
  ),
);

class PlansSheet extends StatefulWidget {
  const PlansSheet({
    super.key,
    required this.plans,
    required this.currentPlan,
    this.status = SubStatus.unknown,
    this.currentInterval,
    this.onPick,
  });

  final List<PlanChoice> plans;
  final String? currentPlan;

  /// The subscription status: only an `active` plan is "already bought".
  final SubStatus status;

  /// `month` / `year` of the paid period (null before the first payment).
  final String? currentInterval;
  final void Function(String planCode, String interval)? onPick;

  @override
  State<PlansSheet> createState() => _PlansSheetState();
}

class _PlansSheetState extends State<PlansSheet> {
  String _interval = 'month';

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final gift = yearlyGiftAr(widget.plans);
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsetsDirectional.all(MdSpace.s4),
        children: [
          Text('الباقات', style: MdType.displayL.copyWith(color: c.text)),
          const SizedBox(height: MdSpace.s3),
          if (widget.plans.any((p) => p.priceYear != null))
            Row(
              children: [
                Expanded(
                  child: MdButton(
                    key: const Key('intervalMonth'),
                    label: 'شهري',
                    kind: _interval == 'month'
                        ? MdButtonKind.primary
                        : MdButtonKind.ghost,
                    onPressed: () => setState(() => _interval = 'month'),
                  ),
                ),
                const SizedBox(width: MdSpace.s2),
                Expanded(
                  child: MdButton(
                    key: const Key('intervalYear'),
                    label: gift == null ? 'سنوي' : 'سنوي ($gift)',
                    kind: _interval == 'year'
                        ? MdButtonKind.primary
                        : MdButtonKind.ghost,
                    onPressed: () => setState(() => _interval = 'year'),
                  ),
                ),
              ],
            ),
          const SizedBox(height: MdSpace.s3),
          if (widget.plans.isEmpty)
            const MdEmptyState(title: 'مفيش بيانات عن الباقات دلوقتي.'),
          for (final p in widget.plans)
            Padding(
              padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s3),
              child: _PlanCard(
                plan: p,
                interval: _interval,
                current: p.code == widget.currentPlan,
                // Already bought only when active AND the same plan and interval;
                // a trial, past_due, suspended or cancelled teacher can pick the current plan, and active monthly -> yearly
                // on the same plan is an upgrade.
                owned:
                    widget.status == SubStatus.active &&
                    p.code == widget.currentPlan &&
                    _interval == widget.currentInterval,
                onPick: widget.onPick,
              ),
            ),
        ],
      ),
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.plan,
    required this.interval,
    required this.current,
    required this.owned,
    required this.onPick,
  });

  final PlanChoice plan;
  final String interval;
  final bool current;
  final bool owned;
  final void Function(String planCode, String interval)? onPick;

  @override
  Widget build(BuildContext context) {
    final outer = MdColors.of(context);
    // The recommended plan is the solid one, unless the teacher already has it.
    final solid = plan.recommended && !current;
    final (green, on) = outer.solid(MdSection.home);
    final c = solid ? outer.onSolid(green, on) : outer;
    final price = interval == 'year' ? plan.priceYear : plan.priceMonth;
    return MdCard(
      key: Key('plan:${plan.code}'),
      fill: solid ? green : null,
      onFill: on,
      outlined: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (current || plan.recommended)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Padding(
                padding: const EdgeInsetsDirectional.only(bottom: 6),
                child: current
                    ? const MdPill(
                        label: 'باقتك الحالية',
                        tone: MdPillTone.caution,
                      )
                    : const MdPill(
                        label: 'الأنسب لأغلب المدرسين',
                        tone: MdPillTone.soft,
                      ),
              ),
            ),
          Text(plan.name, style: MdType.titleL.copyWith(color: c.text)),
          const SizedBox(height: MdSpace.s1),
          Text(
            '${studentsOfferAr(plan.maxStudents)} · '
            '${assistantsOfferAr(plan.maxAssistants)}',
            style: MdType.body.copyWith(color: c.textMuted),
          ),
          if (price != null) ...[
            const SizedBox(height: MdSpace.s1),
            Text(
              '${egp(price)} / ${interval == 'year' ? 'سنة' : 'شهر'}',
              key: Key('price:${plan.code}'),
              style: MdType.headline.copyWith(color: c.text),
            ),
          ],
          if (onPick != null && price != null && !owned) ...[
            const SizedBox(height: MdSpace.s3),
            MdButton(
              key: Key('pick:${plan.code}'),
              label: 'اختار ${plan.name}',
              expand: true,
              onPressed: () => onPick!(plan.code, interval),
            ),
          ],
        ],
      ),
    );
  }
}
