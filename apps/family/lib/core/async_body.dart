import 'package:flutter/material.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../app/teacher_theme.dart';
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
    this.leading,
    this.band,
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

  /// Shown above the skeletons and the failure text, on the band when there is one: the month page keeps its month
  /// and its arrows, so a month that is loading or failed can be left.
  final Widget? leading;

  /// The height of the teacher's band this page opens with, held while there is nothing to show yet; null for a page
  /// without one.
  final double? band;

  @override
  Widget build(BuildContext context) {
    final Widget body;
    if (data != null) {
      body = data!;
    } else if (loading) {
      body = ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        children: [
          if (band != null)
            TeacherBand(
              padding: leading == null
                  ? EdgeInsetsDirectional.zero
                  : const EdgeInsetsDirectional.fromSTEB(4, 0, 4, 12),
              child: leading ?? SizedBox(height: band),
            ),
          for (final h in skeletons)
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(
                MdSpace.s4,
                MdSpace.s3,
                MdSpace.s4,
                0,
              ),
              child: KitSkeleton.box(height: h),
            ),
        ],
      );
    } else {
      body = ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        children: [
          if (band == null)
            ?leading
          else
            TeacherBand(
              padding: const EdgeInsetsDirectional.fromSTEB(4, 0, 4, 12),
              child: leading,
            ),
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
