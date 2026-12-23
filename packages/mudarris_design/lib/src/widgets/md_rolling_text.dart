import 'package:flutter/widgets.dart';

import '../motion.dart';

/// A key number whose digits roll to a new value, like a counter.
///
/// The [Text] is always there, for layout, screen readers and tests; while the
/// digits move it is transparent and the rolling digits are painted over it.
/// On first build the digits roll up from zero when [rollIn] is set.
class MdRollingText extends StatefulWidget {
  const MdRollingText(
    this.text, {
    super.key,
    this.style,
    this.rollIn = true,
    this.smallUnit = false,
  });

  final String text;
  final TextStyle? style;
  final bool rollIn;

  /// Writes what follows the last space (`ج.م`) at a smaller size.
  final bool smallUnit;

  static InlineSpan _span(String s, TextStyle style, bool smallUnit) {
    final at = smallUnit ? s.lastIndexOf(' ') : -1;
    if (at < 0) return TextSpan(text: s, style: style);
    return TextSpan(
      style: style,
      children: [
        TextSpan(text: s.substring(0, at)),
        TextSpan(
          text: s.substring(at),
          style: TextStyle(
            fontSize: (style.fontSize ?? 14) * 0.46,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }

  @override
  State<MdRollingText> createState() => _MdRollingTextState();
}

class _MdRollingTextState extends State<MdRollingText>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
    value: 1,
  )..addStatusListener((_) => setState(() {}));

  /// The digits to roll from, right-aligned with the new ones.
  String _from = '';
  bool _started = false;

  static final _digits = RegExp('[0-9]');
  static String _digitsOf(String s) =>
      _digits.allMatches(s).map((m) => m[0]!).join();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (widget.rollIn) _roll('');
  }

  @override
  void didUpdateWidget(MdRollingText old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) _roll(_digitsOf(old.text));
  }

  void _roll(String from) {
    _from = from;
    if (_digitsOf(widget.text).isEmpty || mdReduceMotion(context)) {
      _c.value = 1;
    } else {
      _c.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = DefaultTextStyle.of(context).style.merge(widget.style);
    final rolling = _c.isAnimating;
    return CustomPaint(
      foregroundPainter: rolling
          ? _RollPainter(
              progress: _c,
              text: widget.text,
              from: _from,
              smallUnit: widget.smallUnit,
              style: style,
              direction: Directionality.of(context),
              scaler: MediaQuery.textScalerOf(context),
            )
          : null,
      child: Text.rich(
        MdRollingText._span(
          widget.text,
          rolling
              ? style.copyWith(color: style.color?.withValues(alpha: 0))
              : style,
          widget.smallUnit,
        ),
        maxLines: 1,
        softWrap: false,
        style: rolling
            ? style.copyWith(color: style.color?.withValues(alpha: 0))
            : style,
      ),
    );
  }
}

class _RollPainter extends CustomPainter {
  _RollPainter({
    required this.progress,
    required this.text,
    required this.from,
    required this.smallUnit,
    required this.style,
    required this.direction,
    required this.scaler,
  }) : super(repaint: progress);

  final Animation<double> progress;
  final String text;
  final String from;
  final bool smallUnit;
  final TextStyle style;
  final TextDirection direction;
  final TextScaler scaler;

  TextPainter _layout(String s) => TextPainter(
    text: MdRollingText._span(s, style, smallUnit),
    textDirection: direction,
    textScaler: scaler,
    maxLines: 1,
  )..layout();

  late final TextPainter _whole = _layout(text);
  late final List<TextPainter> _digit = [
    for (var d = 0; d < 10; d++) _layout('$d'),
  ];

  /// Each digit of [text]: its box, where it starts and where it stops.
  late final List<({Rect box, double from, double to})> _columns = () {
    final at = [
      for (var i = 0; i < text.length; i++)
        if (text.codeUnitAt(i) >= 0x30 && text.codeUnitAt(i) <= 0x39) i,
    ];
    return [
      for (var n = 0; n < at.length; n++)
        if (_whole.getBoxesForSelection(
              TextSelection(baseOffset: at[n], extentOffset: at[n] + 1),
            )
            case [final box, ...])
          (
            box: Rect.fromLTRB(box.left, 0, box.right, _whole.height),
            from: () {
              final j = from.length - (at.length - n);
              return j < 0 ? 0.0 : double.parse(from[j]);
            }(),
            to: double.parse(text[at[n]]),
          ),
    ];
  }();

  @override
  void paint(Canvas canvas, Size size) {
    var still = Path()
      ..addRect(Offset.zero & Size(_whole.width, _whole.height));
    for (final c in _columns) {
      still = Path.combine(
        PathOperation.difference,
        still,
        Path()..addRect(c.box),
      );
    }
    canvas
      ..save()
      ..clipPath(still);
    _whole.paint(canvas, Offset.zero);
    canvas.restore();

    for (var i = 0; i < _columns.length; i++) {
      final c = _columns[i];
      // The units settle last.
      final end = 0.7 + 0.3 * (i + 1) / _columns.length;
      final t = const Cubic(
        0.2,
        0.85,
        0.25,
        1,
      ).transform((progress.value / end).clamp(0, 1).toDouble());
      final value = c.from + (c.to - c.from) * t;
      canvas
        ..save()
        ..clipRect(c.box);
      for (var d = value.floor(); d <= value.ceil(); d++) {
        final p = _digit[d % 10];
        p.paint(
          canvas,
          Offset(c.box.center.dx - p.width / 2, (d - value) * _whole.height),
        );
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_RollPainter old) =>
      old.text != text || old.style != style;
}
