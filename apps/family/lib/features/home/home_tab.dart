import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/di.dart';
import '../../core/async_body.dart';
import '../../core/labels.dart';
import '../../data/family_read_repository.dart';
import '../../data/keyring_store.dart';
import '../shell/shell_cubit.dart';
import 'home_cubit.dart';
import 'parent_home_view.dart';
import 'student_home_view.dart';

/// The home tab for [entry]. A new scope is a new screen: the cubit decodes
/// for one scope.
Widget homeTab(KeyEntry entry) => HomeTab(
  key: ValueKey('home/${entry.entryId}/${entry.scope.wire}'),
  entry: entry,
);

/// `الرئيسية`: the home body for one entry, parent or student by its scope.
class HomeTab extends StatefulWidget {
  const HomeTab({super.key, required this.entry});
  final KeyEntry entry;

  @override
  State<HomeTab> createState() => _HomeTabState();
}

class _HomeTabState extends State<HomeTab> {
  late final HomeCubit _cubit;

  @override
  void initState() {
    super.initState();
    final shell = context.read<ShellCubit>();
    _cubit = HomeCubit(
      reads: getIt<FamilyReadRepository>(),
      entryId: widget.entry.entryId,
      scope: widget.entry.scope,
      recheckScope: shell.recheckScope,
    );
  }

  @override
  void dispose() {
    _cubit.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<HomeCubit, HomeState>(
      bloc: _cubit,
      builder: (context, s) {
        final banner = s.error != null && s.hasData
            ? StaleBanner(s.fetchedAt, error: homeRefreshFailed)
            : null;
        final Widget? data;
        if (s.parent != null && widget.entry.scope == FamilyScope.parent) {
          data = ParentHomeView(s.parent!, banner: banner);
        } else if (s.student != null) {
          data = StudentHomeView(s.student!, banner: banner);
        } else {
          data = null;
        }
        return AsyncBody(
          data: data,
          loading: !s.loaded || s.refreshing || s.rechecking,
          band: 180,
          skeletons: const [130, 130, 120],
          onRefresh: _cubit.refresh,
        );
      },
    );
  }
}
