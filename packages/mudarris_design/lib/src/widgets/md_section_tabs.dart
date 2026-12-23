import 'package:flutter/material.dart';

import '../md_colors.dart';
import '../tokens.g.dart';

/// One tab of [MdSectionTabs].
typedef MdSectionTab = ({String label, IconData icon, MdSection section});

/// Tabs with an icon over a word, driven by the nearest [TabController]. A
/// tinted tile slides between them and takes the colour of the section it
/// lands on, following the finger when the pages are swiped.
class MdSectionTabs extends StatelessWidget {
  const MdSectionTabs({super.key, required this.tabs});

  final List<MdSectionTab> tabs;

  @override
  Widget build(BuildContext context) {
    final controller = DefaultTabController.of(context);
    final c = MdColors.of(context);
    final n = tabs.length;
    return AnimatedBuilder(
      animation: controller.animation!,
      builder: (context, _) {
        final at = controller.animation!.value.clamp(0.0, n - 1.0);
        final a = c.section(tabs[at.floor()].section);
        final b = c.section(tabs[at.ceil()].section);
        final tint = Color.lerp(a.$2, b.$2, at - at.floor())!;
        final now = at.round();
        return SizedBox(
          height: 62,
          child: Material(
            type: MaterialType.transparency,
            child: Stack(
              children: [
                Align(
                  alignment: AlignmentDirectional(
                    n < 2 ? 0 : -1 + 2 * at / (n - 1),
                    0,
                  ),
                  child: FractionallySizedBox(
                    widthFactor: 1 / n,
                    heightFactor: 1,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: tint,
                        borderRadius: BorderRadius.circular(MdRadius.md),
                      ),
                    ),
                  ),
                ),
                Row(
                  children: [
                    for (final (i, t) in tabs.indexed)
                      Expanded(
                        child: Semantics(
                          selected: i == now,
                          button: true,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(MdRadius.md),
                            onTap: () => controller.animateTo(i),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  t.icon,
                                  size: 21,
                                  color: c.section(t.section).$1,
                                ),
                                const SizedBox(height: 4),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 2,
                                  ),
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      t.label,
                                      maxLines: 1,
                                      style: MdType.label.copyWith(
                                        color: i == now
                                            ? c.section(t.section).$1
                                            : c.textMuted,
                                        fontWeight: i == now
                                            ? FontWeight.w600
                                            : FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
