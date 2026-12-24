import 'package:flutter/material.dart';

/// Letters read from the right: Hebrew to Arabic Extended, and the Arabic presentation forms. Not the two sets of digits
/// among them, which are written from the left.
bool _fromRight(int r) =>
    (r >= 0x0590 && r <= 0x08FF || r >= 0xFB1D && r <= 0xFEFC) &&
    !(r >= 0x0660 && r <= 0x0669 || r >= 0x06F0 && r <= 0x06F9);

final _letter = RegExp(r'\p{L}', unicode: true);

/// The direction [text] is read in: that of its first letter, as a browser decides for `dir="auto"`. Without one letter
/// (`2 + 2 = ?`) it reads from the left, or a sum would be turned around.
TextDirection readingDirection(String text) {
  for (final r in text.runes) {
    if (_fromRight(r)) return TextDirection.rtl;
    if (_letter.hasMatch(String.fromCharCode(r))) return TextDirection.ltr;
  }
  return TextDirection.ltr;
}

/// Where text read in [direction] starts to stand on the page's own side: an English question under an Arabic label.
TextAlign alignOnPage(BuildContext context, TextDirection? direction) =>
    direction == null || direction == Directionality.of(context)
    ? TextAlign.start
    : TextAlign.end;

/// Something a person wrote, in whatever language (a question, an answer): read in its own direction, standing on the page's
/// side.
class MdReadText extends StatelessWidget {
  const MdReadText(
    this.text, {
    super.key,
    this.style,
    this.maxLines,
    this.overflow,
  });

  final String text;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;

  @override
  Widget build(BuildContext context) {
    final direction = readingDirection(text);
    return SizedBox(
      width: double.infinity,
      child: Text(
        text,
        style: style,
        maxLines: maxLines,
        overflow: overflow,
        textDirection: direction,
        textAlign: alignOnPage(context, direction),
      ),
    );
  }
}

/// Rebuilds a field while its first letter decides the direction it is read in; empty, it is the page's own, so the hint
/// stands where every hint does.
class MdReadsAsTyped extends StatelessWidget {
  const MdReadsAsTyped({
    super.key,
    required this.controller,
    required this.builder,
  });

  final TextEditingController controller;
  final Widget Function(BuildContext context, TextDirection direction) builder;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => builder(
      context,
      controller.text.trim().isEmpty
          ? Directionality.of(context)
          : readingDirection(controller.text),
    ),
  );
}
