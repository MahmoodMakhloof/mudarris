import 'package:flutter/widgets.dart';

import '../tokens.g.dart';

/// Text painted with the champagne gradient, for key numbers only.
///
/// The text is drawn opaque and recoloured through a [ShaderMask], so the
/// gradient spans the laid-out glyph box whatever the font size.
class MdGoldText extends StatelessWidget {
  const MdGoldText(this.text, {super.key, this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final base = DefaultTextStyle.of(context).style.merge(style);
    return ShaderMask(
      blendMode: BlendMode.srcIn,
      shaderCallback: MdGradients.champagne.createShader,
      child: Text(text, style: base.copyWith(color: const Color(0xFFFFFFFF))),
    );
  }
}
