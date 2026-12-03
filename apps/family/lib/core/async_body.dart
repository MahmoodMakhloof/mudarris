import 'package:flutter/material.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import 'labels.dart';

/// The one loading / failed / data body of every cached page: [data] when the
/// page has something to show (a stale cached body included), else skeletons
/// while [loading], else the Arabic failure state with a retry. Always a
/// scrollable inside a [RefreshIndicator], so pull-to-refresh works in every
/// state.
class AsyncBody extends StatelessWidget {
  const AsyncBody({
    super.key,
    required this.data,
    required this.loading,
    required this.skeletons,
    required this.onRefresh,
    this.failedTitle = homeLoadFailed,
    this.failedLeading,
  });

  /// The loaded page, or null when there is nothing to show yet.
  final Widget? data;

  /// No data yet and a load, refresh or scope re-check is under way (or none
  /// has finished).
  final bool loading;

  /// The skeleton box heights, top to bottom.
  final List<double> skeletons;

  /// Pull-to-refresh and the retry button.
  final Future<void> Function() onRefresh;
  final String failedTitle;

  /// Shown above the failure text (the month page keeps its month arrows).
  final Widget? failedLeading;

  @override
  Widget build(BuildContext context) {
    final Widget body;
    if (data != null) {
      body = data!;
    } else if (loading) {
      body = ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsetsDirectional.all(MdSpace.s4),
        children: [
          for (var i = 0; i < skeletons.length; i++) ...[
            if (i > 0) const SizedBox(height: MdSpace.s3),
            KitSkeleton.box(height: skeletons[i]),
          ],
        ],
      );
    } else {
      body = ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          ?failedLeading,
          MdEmptyState(
            title: failedTitle,
            action: MdButton(label: homeRetry, onPressed: onRefresh),
          ),
        ],
      );
    }
    return RefreshIndicator(onRefresh: onRefresh, child: body);
  }
}
