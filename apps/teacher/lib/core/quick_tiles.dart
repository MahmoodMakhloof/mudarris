import 'package:flutter/material.dart';
import 'package:mudarris_design/mudarris_design.dart';

/// One thing to do, on a tile in the colour of its part of the app.
typedef QuickAction = ({
  Key? key,
  String label,
  IconData icon,
  MdSection section,
  VoidCallback onTap,
});

/// The things done most, side by side: a large solid tile over its word.
class QuickTiles extends StatelessWidget {
  const QuickTiles(this.items, {super.key});

  final List<QuickAction> items;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsetsDirectional.symmetric(
        horizontal: 8,
        vertical: 14,
      ),
      child: Row(
        children: [
          for (final i in items)
            Expanded(
              child: Semantics(
                button: true,
                child: InkWell(
                  key: i.key,
                  borderRadius: BorderRadius.circular(MdRadius.xxl),
                  onTap: i.onTap,
                  child: Padding(
                    padding: const EdgeInsetsDirectional.symmetric(vertical: 2),
                    child: Column(
                      children: [
                        MdIconTile(i.icon, section: i.section, size: 62),
                        const SizedBox(height: 8),
                        // Five to a row in large text: smaller, never cut.
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            i.label,
                            maxLines: 1,
                            style: MdType.bodyS.copyWith(
                              color: MdColors.of(context).text,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
