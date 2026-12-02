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
  });

  final Money m;
  final AmountSize size;
  final bool hidden;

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

  @override
  Widget build(BuildContext context) {
    final text = hidden ? mask : label(m);
    final style = styleFor(size);
    if (size == AmountSize.hero) {
      // Big numbers shrink rather than overflow on narrow phones.
      return FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerStart,
        child: MdGoldText(text, style: style),
      );
    }
    return Text(
      text,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.fade,
      style: style.copyWith(color: MdColors.of(context).text),
    );
  }
}
