import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/di.dart';
import '../../core/labels.dart';
import '../../data/family_read_repository.dart';
import '../../data/keyring_store.dart';
import '../../l10n/gen/app_localizations.dart';
import '../shell/child_shell.dart';
import '../shell/shell_cubit.dart';
import 'home_cubit.dart';
import 'parent_home_view.dart';
import 'student_home_view.dart';

/// The tab builder of the shell: the home tab is real, the other tabs stay
/// placeholders until their tasks land.
Widget familyTabBuilder(BuildContext context, ShellTab tab, KeyEntry entry) =>
    switch (tab) {
      ShellTab.home => HomeTab(
        // A new scope is a new screen: the cubit decodes for one scope.
        key: ValueKey('home/${entry.entryId}/${entry.scope.wire}'),
        entry: entry,
      ),
      _ => Center(
        child: MdEmptyState(
          title: tabLabel(tab),
          body: AppLocalizations.of(context).comingSoon,
        ),
      ),
    };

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
        final Widget body;
        if (s.parent != null && widget.entry.scope == FamilyScope.parent) {
          body = ParentHomeView(s.parent!, banner: banner);
        } else if (s.student != null) {
          body = StudentHomeView(s.student!, banner: banner);
        } else if (!s.loaded || s.refreshing || s.rechecking) {
          body = const _Loading();
        } else {
          body = _Failed(onRetry: _cubit.refresh);
        }
        return RefreshIndicator(onRefresh: _cubit.refresh, child: body);
      },
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) => ListView(
    physics: const AlwaysScrollableScrollPhysics(),
    padding: const EdgeInsetsDirectional.all(MdSpace.s4),
    children: const [
      KitSkeleton.box(height: 96),
      SizedBox(height: MdSpace.s3),
      KitSkeleton.box(height: 120),
      SizedBox(height: MdSpace.s3),
      KitSkeleton.box(height: 120),
    ],
  );
}

class _Failed extends StatelessWidget {
  const _Failed({required this.onRetry});
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) => ListView(
    physics: const AlwaysScrollableScrollPhysics(),
    children: [
      MdEmptyState(
        title: homeLoadFailed,
        action: MdButton(label: homeRetry, onPressed: onRetry),
      ),
    ],
  );
}
