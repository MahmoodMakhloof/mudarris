import 'package:flutter/widgets.dart';
import 'package:mudarris_design/mudarris_design.dart';

/// A static loading placeholder in the hairline tone.
///
/// Deliberately not animated: an endless shimmer would keep
/// `pumpAndSettle` from settling in every screen test that shows one.
class KitSkeleton extends StatelessWidget {
  /// A text line. Without [width] it fills the available width.
  const KitSkeleton.line({super.key, this.width, this.height = 12})
    : radius = MdRadius.xs;

  /// A block (avatar, card, chart). Without [width] it fills the width.
  const KitSkeleton.box({
    super.key,
    this.width,
    required this.height,
    this.radius = MdRadius.md,
  });

  final double? width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: SizedBox(
        width: width ?? double.infinity,
        height: height,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: MdColors.of(context).hairline,
            borderRadius: BorderRadius.circular(radius),
          ),
        ),
      ),
    );
  }
}
