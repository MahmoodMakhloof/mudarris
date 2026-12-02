final _re = RegExp(r'^(-?)(\d{1,10})(?:\.(\d{1,2}))?$');

/// Exam marks in hundredths. Never goes through `double`.
class Marks {
  const Marks(this.hundredths);

  final int hundredths;

  static Marks parse(String s) {
    final m = _re.firstMatch(s);
    if (m == null) throw FormatException('Invalid marks', s);
    final v = int.parse(m.group(2)!) * 100 +
        int.parse((m.group(3) ?? '').padRight(2, '0'));
    return Marks(m.group(1) == '-' ? -v : v);
  }

  /// Always 2 decimals.
  String toWire() {
    final a = hundredths.abs();
    return '${hundredths < 0 ? '-' : ''}${a ~/ 100}.${(a % 100).toString().padLeft(2, '0')}';
  }

  @override
  bool operator ==(Object other) => other is Marks && other.hundredths == hundredths;

  @override
  int get hashCode => hundredths.hashCode;

  @override
  String toString() => 'Marks(${toWire()})';
}
