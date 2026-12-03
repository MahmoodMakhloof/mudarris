import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/di.dart';
import '../../core/labels.dart';
import '../../data/family_read_repository.dart';
import '../../data/keyring_store.dart';
import '../shell/shell_cubit.dart';
import 'exam_detail_page.dart';
import 'exam_row.dart';
import 'exams_cubit.dart';
import 'trend_chart.dart';

/// `الامتحانات`: the trend and the released results, for a parent or a student
/// entry alike (marks are not money). Tapping a result opens its detail.
class ExamsPage extends StatefulWidget {
  const ExamsPage({super.key, required this.entry});
  final KeyEntry entry;

  @override
  State<ExamsPage> createState() => _ExamsPageState();
}

class _ExamsPageState extends State<ExamsPage> {
  late final ExamsCubit _cubit;

  @override
  void initState() {
    super.initState();
    _cubit = ExamsCubit(
      reads: getIt<FamilyReadRepository>(),
      entryId: widget.entry.entryId,
      recheckScope: context.read<ShellCubit>().recheckScope,
    );
  }

  @override
  void dispose() {
    _cubit.close();
    super.dispose();
  }

  void _open(String examId) {
    final gid = context.read<ShellCubit>().state.selectedGroupId;
    if (gid == null) return;
    context.push(
      '/child/$gid/exam/$examId',
      extra: ExamDetailArgs(
        widget.entry.entryId,
        context.read<ShellCubit>().recheckScope,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<ExamsCubit, ExamsState>(
      bloc: _cubit,
      builder: (context, s) {
        final Widget body;
        if (s.hasData) {
          body = _Loaded(
            s,
            onOpen: _open,
            onMore: _cubit.loadMore,
            banner: s.error != null
                ? StaleBanner(s.fetchedAt, error: homeRefreshFailed)
                : null,
          );
        } else if (!s.loaded || s.refreshing || s.rechecking) {
          body = ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsetsDirectional.all(MdSpace.s4),
            children: const [
              KitSkeleton.box(height: 180),
              SizedBox(height: MdSpace.s3),
              KitSkeleton.box(height: 88),
              SizedBox(height: MdSpace.s3),
              KitSkeleton.box(height: 88),
            ],
          );
        } else {
          body = ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            children: [
              MdEmptyState(
                title: homeLoadFailed,
                action: MdButton(label: homeRetry, onPressed: _cubit.refresh),
              ),
            ],
          );
        }
        return RefreshIndicator(onRefresh: _cubit.refresh, child: body);
      },
    );
  }
}

class _Loaded extends StatelessWidget {
  const _Loaded(
    this.s, {
    required this.onOpen,
    required this.onMore,
    this.banner,
  });
  final ExamsState s;
  final void Function(String examId) onOpen;
  final VoidCallback onMore;
  final Widget? banner;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    if (s.items.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsetsDirectional.all(MdSpace.s4),
        children: [
          ?banner,
          const MdEmptyState(title: examsEmpty),
        ],
      );
    }
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsetsDirectional.all(MdSpace.s4),
      children: [
        ?banner,
        MdCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                examsTrendTitle,
                style: MdType.bodyStrong.copyWith(color: c.text),
              ),
              const SizedBox(height: MdSpace.s3),
              TrendChart(percents: s.trend),
            ],
          ),
        ),
        const SizedBox(height: MdSpace.s3),
        for (final e in s.items) ExamRow(e, onTap: () => onOpen(e.examId)),
        if (s.loadingMore)
          const KitSkeleton.box(height: 48)
        else if (s.hasMore || s.moreFailed)
          Padding(
            padding: const EdgeInsetsDirectional.only(top: MdSpace.s2),
            child: MdButton(
              label: s.moreFailed ? examsLoadMoreFailed : examsLoadMore,
              onPressed: onMore,
            ),
          ),
      ],
    );
  }
}

/// The exams tab body for one entry (parent or student).
Widget examsTab(KeyEntry entry) => ExamsPage(
  // A new scope is a new screen: the cubit is built for one scope.
  key: ValueKey('exams/${entry.entryId}/${entry.scope.wire}'),
  entry: entry,
);
