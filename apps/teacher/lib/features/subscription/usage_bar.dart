import 'package:flutter/material.dart';
import 'package:mudarris_design/mudarris_design.dart';

/// How full a limit is: amber from 80%, red at 100% (or more), normal otherwise.
enum UsageTone { normal, amber, red }

/// The tone of [used] against [limit]. A null [limit] is unlimited (always normal). A
/// limit of zero or less is already full (never divides).
UsageTone usageTone(int used, int? limit) {
  if (limit == null) return UsageTone.normal;
  if (limit <= 0 || used >= limit) return UsageTone.red;
  // Integer maths: used / limit >= 0.8.
  if (used * 5 >= limit * 4) return UsageTone.amber;
  return UsageTone.normal;
}

/// `x / limit` (or `x · بدون حد`) with a bar that turns amber and then red.
class UsageBar extends StatelessWidget {
  const UsageBar({
    super.key,
    required this.label,
    required this.used,
    required this.limit,
  });

  final String label;
  final int used;

  /// Null = unlimited.
  final int? limit;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final tone = usageTone(used, limit);
    final fill = switch (tone) {
      UsageTone.normal => c.primary,
      UsageTone.amber => c.cautionFill,
      UsageTone.red => c.warnFill,
    };
    final ink = switch (tone) {
      UsageTone.normal => c.text,
      UsageTone.amber => c.caution,
      UsageTone.red => c.warn,
    };
    final l = limit;
    final fraction = l == null || l <= 0 ? (l == null ? 0.0 : 1.0) : (used / l);
    return Semantics(
      label: l == null ? '$label $used' : '$label $used من $l',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: MdType.bodyStrong.copyWith(color: c.text),
                ),
              ),
              Text(
                l == null ? '$used · من غير حد' : '$used/$l',
                key: const Key('usageValue'),
                style: MdType.titleM.copyWith(color: ink),
              ),
            ],
          ),
          const SizedBox(height: MdSpace.s2),
          ClipRRect(
            borderRadius: BorderRadius.circular(MdRadius.pill),
            child: SizedBox(
              height: 14,
              child: Stack(
                children: [
                  Positioned.fill(child: ColoredBox(color: c.surfaceSunken)),
                  Positioned.fill(
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: FractionallySizedBox(
                        key: Key('usageFill:${tone.name}'),
                        widthFactor: fraction.clamp(0.0, 1.0),
                        heightFactor: 1,
                        child: ColoredBox(color: fill),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
