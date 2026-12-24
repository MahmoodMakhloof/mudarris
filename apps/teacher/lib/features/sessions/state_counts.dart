import 'package:flutter/material.dart';
import 'package:mudarris_design/mudarris_design.dart';

/// One state of [StateCounts]: its word and the sign it has on the buttons, how many, and its colour as text and as a bar.
typedef StateCount = ({
  Key? key,
  String label,
  IconData? icon,
  int n,
  Color ink,
  Color fill,
});

/// How many of each state, in figures side by side in the state's colour, over one bar of the same parts. The figures
/// roll as marks are made.
class StateCounts extends StatelessWidget {
  const StateCounts(
    this.states, {
    super.key,
    this.raised = false,
    this.rest = 0,
  });

  final List<StateCount> states;

  /// How many have none of them, when that is not a state of its own: they are the pale end of the bar.
  final int rest;

  /// The card lies over the edge of a band.
  final bool raised;

  @override
  Widget build(BuildContext context) => MdCard(
    raised: raised,
    padding: const EdgeInsetsDirectional.fromSTEB(14, 12, 14, 16),
    child: Column(
      children: [
        Row(
          // A long word shrinks to its column: the figures stay on one line all the same.
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final s in states)
              Expanded(
                child: Semantics(
                  label: '${s.label} ${s.n}',
                  excludeSemantics: true,
                  child: Column(
                    key: s.key,
                    children: [
                      MdRollingText(
                        '${s.n}',
                        rollIn: false,
                        style: MdType.displayL.copyWith(
                          color: s.ink,
                          height: 1.2,
                        ),
                      ),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          children: [
                            if (s.icon != null) ...[
                              Icon(s.icon, size: 15, color: s.ink),
                              const SizedBox(width: 3),
                            ],
                            Text(
                              s.label,
                              maxLines: 1,
                              style: MdType.bodyS.copyWith(
                                color: MdColors.of(context).paper.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 9),
        MdStackedBar(
          segments: [
            for (final s in states) (value: s.n, color: s.fill),
            // Always there, or the bar could not move from having it to not.
            (value: rest, color: MdColors.of(context).paper.idle),
          ],
        ),
      ],
    ),
  );
}
