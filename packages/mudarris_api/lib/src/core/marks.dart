final _re = RegExp(r'^(\d{1,4})(?:\.(\d{1,2}))?$');

/// Non-negative exam marks (at most 9999.99, like the API's `MARKS_RE`) in hundredths. Never goes through `double`.
class Marks {
  const Marks(this.hundredths);

  final int hundredths;

  static Marks parse(String s) {
    final m = _re.firstMatch(s);
    if (m == null) throw FormatException('Invalid marks', s);
    return Marks(int.parse(m.group(1)!) * 100 +
        int.parse((m.group(2) ?? '').padRight(2, '0')));
  }

  /// Always 2 decimals.
  String toWire() {
    return '${hundredths ~/ 100}.${(hundredths % 100).toString().padLeft(2, '0')}';
  }

  @override
  bool operator ==(Object other) => other is Marks && other.hundredths == hundredths;

  @override
  int get hashCode => hundredths.hashCode;

  @override
  String toString() => 'Marks(${toWire()})';
}
