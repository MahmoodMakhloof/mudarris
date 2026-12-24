import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';

/// Exam marks as `17 / 20` (a trailing `.00` is dropped, `17.5` stays). Marks
/// are not money: no currency, no [AmountText].
String marksLabel(Marks m) {
  final w = m.toWire();
  if (w.endsWith('.00')) return w.substring(0, w.length - 3);
  return w.endsWith('0') ? w.substring(0, w.length - 1) : w;
}

class MarksText extends StatelessWidget {
  const MarksText(this.score, this.total, {super.key, this.style});

  final Marks score;
  final Marks total;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) =>
      // No spaces: «17 / 20» is laid out right to left and reads «20 / 17».
      Text('${marksLabel(score)}/${marksLabel(total)}', style: style);
}

/// `85`, `62.5` or `91.7` (Western digits, one place at most, no trailing `.0`), without the `%`. Only a full mark
/// reads `100`.
String percentLabel(num p) {
  final r = p < 100 && p > 99.9 ? 99.9 : (p * 10).round() / 10;
  return r == r.roundToDouble() ? '${r.round()}' : '$r';
}
