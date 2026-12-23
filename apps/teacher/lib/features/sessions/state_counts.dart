import 'package:flutter/material.dart';
import 'package:mudarris_design/mudarris_design.dart';

/// One state of [StateCounts]: its word, how many, and its colour as text and as a bar.
typedef StateCount = ({Key? key, String label, int n, Color ink, Color fill});

/// How many of each state, in figures side by side in the state's colour, over one bar of the same parts. The figures
/// roll as marks are made.
class StateCounts extends StatelessWidget {
  const StateCounts(this.states, {super.key, this.raised = false});

  final List<StateCount> states;

  /// The card lies over the edge of a band.
  final bool raised;

  @override
  Widget build(BuildContext context) => MdCard(
    raised: raised,
    padding: const EdgeInsetsDirectional.fromSTEB(14, 12, 14, 16),
    child: Column(
      children: [
        Row(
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
                        child: Text(
                          s.label,
                          maxLines: 1,
                          style: MdType.bodyS.copyWith(
                            color: MdColors.of(context).paper.textMuted,
                          ),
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
          segments: [for (final s in states) (value: s.n, color: s.fill)],
        ),
      ],
    ),
  );
}
