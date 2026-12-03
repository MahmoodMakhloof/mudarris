import 'package:flutter/widgets.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

/// Sizes of [AmountText].
enum AmountSize {
  /// Inline in rows and forms (`MdType.body`).
  body,

  /// Card totals (`MdType.titleM`).
  title,

  /// The one key number on a screen: champagne [MdGoldText] at
  /// `MdType.displayL`.
  hero,
}

/// An amount of money with Western digits and the `ج.م` currency, e.g.
/// `48,250 ج.م` or `1,250.50 ج.م`.
///
/// [hidden] (privacy mode) renders `•••` with no digit at all.
class AmountText extends StatelessWidget {
  const AmountText(
    this.m, {
    super.key,
    this.size = AmountSize.body,
    this.hidden = false,
    this.color,
  });

  final Money m;
  final AmountSize size;
  final bool hidden;

  /// Overrides the theme text colour (not the gold hero gradient).
  final Color? color;

  /// The currency suffix.
  static const currency = 'ج.م';

  /// What hidden amounts show.
  static const mask = '•••';

  /// `m.display()` plus ` ج.م`. A negative number is wrapped in a
  /// left-to-right isolate (U+2066 … U+2069) so the minus stays on its left
  /// inside RTL text instead of jumping after the digits.
  static String label(Money m) {
    final n = m.display();
    return m.isNegative ? '\u2066$n\u2069 $currency' : '$n $currency';
  }

  /// The text style for [size] (colour comes from the theme).
  static TextStyle styleFor(AmountSize size) => switch (size) {
    AmountSize.body => MdType.bodyStrong,
    AmountSize.title => MdType.titleM,
    AmountSize.hero => MdType.displayL,
  };

  /// What screen readers announce for a negative amount: «سالب N جنيه», N
  /// without the minus. Null (the visible text is read) otherwise.
  static String? semanticsLabel(Money m) =>
      m.isNegative ? 'سالب ${Money(-m.piastres).display()} جنيه' : null;

  @override
  Widget build(BuildContext context) {
    final style = styleFor(size);
    if (hidden) {
      return Semantics(
        label: 'مبلغ مخفي',
        excludeSemantics: true,
        child: _fit(_paint(context, mask, style)),
      );
    }
    final painted = _fit(_paint(context, label(m), style));
    final spoken = semanticsLabel(m);
    if (spoken == null) return painted;
    return Semantics(label: spoken, excludeSemantics: true, child: painted);
  }

  Widget _paint(BuildContext context, String text, TextStyle style) =>
      size == AmountSize.hero
      ? MdGoldText(text, style: style)
      : Text(
          text,
          maxLines: 1,
          softWrap: false,
          style: style.copyWith(color: color ?? MdColors.of(context).text),
        );

  /// Large amounts shrink to fit rather than clip or overflow.
  Widget _fit(Widget child) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: AlignmentDirectional.centerStart,
    child: child,
  );
}
