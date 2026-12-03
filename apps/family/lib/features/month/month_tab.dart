import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/di.dart';
import '../../core/labels.dart';
import '../../data/family_read_repository.dart';
import '../../data/keyring_store.dart';
import '../shell/shell_cubit.dart';
import 'month_cubit.dart';
import 'month_data.dart';
import 'month_deep_link.dart';
import 'month_view.dart';

/// One month screen (attendance or homework) for one entry. [decode] gets the
/// scope so a student render never carries notes.
class MonthTab extends StatefulWidget {
  const MonthTab({
    super.key,
    required this.entry,
    required this.path,
    required this.decode,
    required this.legend,
  });

  final KeyEntry entry;
  final String path;
  final MonthData Function(Map<String, dynamic> json, {required bool parent})
  decode;
  final List<(String, DayTone)> legend;

  @override
  State<MonthTab> createState() => _MonthTabState();
}

class _MonthTabState extends State<MonthTab> {
  late final MonthCubit _cubit;
  late final bool _parent = widget.entry.scope == FamilyScope.parent;

  @override
  void initState() {
    super.initState();
    _cubit = MonthCubit(
      reads: getIt<FamilyReadRepository>(),
      entryId: widget.entry.entryId,
      path: widget.path,
      decode: (j) => widget.decode(j, parent: _parent),
      recheckScope: context.read<ShellCubit>().recheckScope,
      initialMonth: MonthDeepLink.of(context),
    );
  }

  @override
  void dispose() {
    _cubit.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<MonthCubit, MonthState>(
      bloc: _cubit,
      builder: (context, s) {
        final d = s.data;
        final Widget body;
        if (d != null) {
          body = MonthView(
            data: d,
            showNotes: _parent,
            canPrev: _cubit.canPrev,
            canNext: _cubit.canNext,
            onPrev: _cubit.prev,
            onNext: _cubit.next,
            legend: widget.legend,
            banner: s.error != null
                ? StaleBanner(s.fetchedAt, error: homeRefreshFailed)
                : null,
          );
        } else if (!s.loaded || s.refreshing || s.rechecking) {
          body = ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsetsDirectional.all(MdSpace.s4),
            children: const [
              KitSkeleton.box(height: 48),
              SizedBox(height: MdSpace.s3),
              KitSkeleton.box(height: 240),
            ],
          );
        } else {
          body = ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            children: [
              if (s.serverToday != null)
                Padding(
                  padding: const EdgeInsetsDirectional.all(MdSpace.s2),
                  child: Row(
                    children: [
                      IconButton(
                        key: const Key('month-prev'),
                        tooltip: monthPrev,
                        onPressed: _cubit.canPrev ? _cubit.prev : null,
                        icon: const Icon(Icons.chevron_right),
                      ),
                      const Spacer(),
                      IconButton(
                        key: const Key('month-next'),
                        tooltip: monthNext,
                        onPressed: _cubit.canNext ? _cubit.next : null,
                        icon: const Icon(Icons.chevron_left),
                      ),
                    ],
                  ),
                ),
              MdEmptyState(
                title: monthLoadFailed,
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
