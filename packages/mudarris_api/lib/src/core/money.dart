import 'digits.dart';

final _wireRe = RegExp(r'^(-?)(\d{1,10})(?:\.(\d{1,2}))?$');

/// Exact money in piastres. Never goes through `double`.
class Money {
  const Money(this.piastres);

  final int piastres;

  static const zero = Money(0);

  /// Parses an API decimal string (`250`, `250.5`, `-10.50`); throws [FormatException].
  static Money parse(String wire) {
    final m = _wireRe.firstMatch(wire);
    if (m == null) throw FormatException('Invalid money', wire);
    final frac = (m.group(3) ?? '').padRight(2, '0');
    final v = int.parse(m.group(2)!) * 100 + int.parse(frac);
    return Money(m.group(1) == '-' ? -v : v);
  }

  /// Parses user-typed text (Arabic digits, `,` grouping); null if invalid.
  static Money? tryParseInput(String userText) {
    final t = normalizeDigits(userText).trim().replaceAll(',', '');
    final m = RegExp(r'^(\d{1,10})(?:\.(\d{1,2}))?$').firstMatch(t);
    if (m == null) return null;
    return Money(
        int.parse(m.group(1)!) * 100 + int.parse((m.group(2) ?? '').padRight(2, '0')));
  }

  /// Always 2 decimals, e.g. `1250.00`.
  String toWire() {
    final a = piastres.abs();
    final frac = (a % 100).toString().padLeft(2, '0');
    return '${piastres < 0 ? '-' : ''}${a ~/ 100}.$frac';
  }

  /// Grouped for UI: `1,250` or `1,250.50`.
  String display() {
    final a = piastres.abs();
    final whole = (a ~/ 100).toString();
    final g = StringBuffer();
    for (var i = 0; i < whole.length; i++) {
      if (i > 0 && (whole.length - i) % 3 == 0) g.write(',');
      g.write(whole[i]);
    }
    final cents = a % 100;
    final frac = cents == 0 ? '' : '.${cents.toString().padLeft(2, '0')}';
    return '${piastres < 0 ? '-' : ''}$g$frac';
  }

  Money operator +(Money o) => Money(piastres + o.piastres);
  Money operator -(Money o) => Money(piastres - o.piastres);

  bool get isNegative => piastres < 0;

  @override
  bool operator ==(Object other) => other is Money && other.piastres == piastres;

  @override
  int get hashCode => piastres.hashCode;

  @override
  String toString() => 'Money(${toWire()})';
}
