import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../core/pick_sheets.dart';
import '../../data/repos/money_repository.dart';
import '../settings/settings_widgets.dart';
import 'money_labels.dart';
import 'money_support.dart';

/// The months the calendar shows: the tenant's month plus two ahead (the server's
/// limit), back nine months.
List<String> calendarMonths(String today) {
  final cur = today.substring(0, 7);
  return [for (var i = kMonthsAhead; i >= -9; i--) shiftMonth(cur, i)];
}

const kMonthsAhead = 2;

String percentLabelAr(int p) => switch (p) {
  100 => 'كامل',
  50 => 'نصف',
  0 => 'إجازة',
  _ => '$p%',
};

/// المزيد > الإعدادات > تقويم الحساب: a month can be full (100 %), half, a
/// holiday (0 %) or any whole percent. Saving reprices that month's unpaid
/// invoices on the server (paid ones get a proposal instead). Needs
/// `manage_settings` (fail closed; the router redirects too).
class BillingCalendarPage extends StatefulWidget {
  const BillingCalendarPage({super.key, required this.money});

  final MoneyAccess money;

  @override
  State<BillingCalendarPage> createState() => _BillingCalendarPageState();
}

class _BillingCalendarPageState extends State<BillingCalendarPage> {
  List<String>? _months;
  final _busy = <String>{};

  @override
  void initState() {
    super.initState();
    widget.money.today().then((t) {
      if (mounted) setState(() => _months = calendarMonths(t));
    });
  }

  Future<void> _set(String month, int percent) async {
    if (!_busy.add(month)) return;
    setState(() {});
    try {
      await widget.money.setCalendar(month, percent);
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('تم الحفظ، وهتتعاد حسبة فواتير الشهر')),
        );
      }
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(SnackBar(content: Text(moneyErrorAr(e))));
      }
    } finally {
      _busy.remove(month);
      if (mounted) setState(() {});
    }
  }

  Future<void> _custom(String month, int current) async {
    final p = await showMoneyDialog<int>(
      context,
      (dialogContext) => _PercentDialog(month: month, initial: current),
    );
    if (p != null) await _set(month, p);
  }

  @override
  Widget build(BuildContext context) {
    final months = _months;
    return SettingsScaffold(
      title: 'تقويم الحساب',
      child: months == null
          ? const Center(child: CircularProgressIndicator())
          : StreamBuilder<Map<String, int>>(
              stream: widget.money.watchCalendar(),
              builder: (context, snap) {
                if (snap.hasError) {
                  return const Center(
                    child: MdEmptyState(title: 'تعذّر تحميل التقويم'),
                  );
                }
                final cal = snap.data ?? const <String, int>{};
                final c = MdColors.of(context);
                // This month first, then the coming ones; what is past comes after, the newest first.
                final ahead = months.take(kMonthsAhead + 1).toList().reversed;
                final past = months.skip(kMonthsAhead + 1).toList();
                return ListView(
                  padding: const EdgeInsetsDirectional.all(MdSpace.s4),
                  children: [
                    Text(
                      'شهر نصّه إجازة؟ اختار «نصف» وفواتيره تنزل بالنص لوحدها.',
                      style: MdType.bodyS.copyWith(color: c.textMuted),
                    ),
                    const SizedBox(height: MdSpace.s3),
                    for (final m in [...ahead, ...past]) ...[
                      if (m == past.firstOrNull)
                        const Padding(
                          padding: EdgeInsetsDirectional.symmetric(
                            vertical: MdSpace.s3,
                          ),
                          child: SectionTitle('شهور فاتت'),
                        ),
                      Padding(
                        padding: const EdgeInsetsDirectional.only(
                          bottom: MdSpace.s2,
                        ),
                        child: _MonthRow(
                          month: m,
                          percent: cal[m] ?? 100,
                          busy: _busy.contains(m),
                          onSet: (p) => _set(m, p),
                          onCustom: () => _custom(m, cal[m] ?? 100),
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
    );
  }
}

class _MonthRow extends StatelessWidget {
  const _MonthRow({
    required this.month,
    required this.percent,
    required this.busy,
    required this.onSet,
    required this.onCustom,
  });

  final String month;
  final int percent;
  final bool busy;
  final void Function(int percent) onSet;
  final VoidCallback onCustom;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    const presets = [100, 50, 0];
    return MdCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  monthLabelAr(month),
                  style: MdType.bodyStrong.copyWith(color: c.text),
                ),
              ),
              Text(
                '$percent%',
                key: Key('percent:$month'),
                style: MdType.bodyStrong.copyWith(color: c.textMuted),
              ),
            ],
          ),
          const SizedBox(height: MdSpace.s2),
          Row(
            spacing: MdSpace.s2,
            children: [
              for (final p in presets)
                Expanded(
                  child: PickCell(
                    key: Key('cal:$month:$p'),
                    label: percentLabelAr(p),
                    height: 44,
                    section: MdSection.money,
                    selected: percent == p,
                    onTap: busy ? null : () => onSet(p),
                  ),
                ),
              Expanded(
                child: PickCell(
                  key: Key('cal:$month:custom'),
                  label: presets.contains(percent) ? 'نسبة' : '$percent%',
                  height: 44,
                  section: MdSection.money,
                  selected: !presets.contains(percent),
                  onTap: busy ? null : onCustom,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PercentDialog extends StatefulWidget {
  const _PercentDialog({required this.month, required this.initial});

  final String month;
  final int initial;

  @override
  State<_PercentDialog> createState() => _PercentDialogState();
}

class _PercentDialogState extends State<_PercentDialog> {
  late final _controller = TextEditingController(text: '${widget.initial}');
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final t = normalizeDigits(_controller.text).trim();
    final v = int.tryParse(t);
    if (v == null || v < 0 || v > 100) {
      setState(() => _error = 'اكتب رقمًا صحيحًا من 0 إلى 100');
      return;
    }
    Navigator.of(context).pop(v);
  }

  @override
  Widget build(BuildContext context) => MoneyDialogShell(
    title: 'نسبة شهر ${monthLabelAr(widget.month)}',
    content: [
      MdTextField(
        key: const Key('percentField'),
        label: 'النسبة من 0 إلى 100',
        controller: _controller,
        error: _error,
        keyboardType: TextInputType.number,
        textDirection: TextDirection.ltr,
        autofocus: true,
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
      ),
    ],
    actions: [
      MdButton(
        key: const Key('percentCancel'),
        label: 'إلغاء',
        kind: MdButtonKind.ghost,
        onPressed: () => Navigator.of(context).pop(),
      ),
      MdButton(key: const Key('percentSave'), label: 'حفظ', onPressed: _save),
    ],
  );
}
