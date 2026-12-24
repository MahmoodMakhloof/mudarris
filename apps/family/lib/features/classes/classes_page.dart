import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/di.dart';
import '../../app/teacher_theme.dart';
import '../../core/async_body.dart';
import '../../core/dates.dart';
import '../../core/labels.dart';
import '../../data/child_groups.dart';
import '../../data/family_read_repository.dart';
import '../../data/keyring_store.dart';
import '../month/month_cubit.dart';
import '../month/month_data.dart';
import '../month/month_view.dart' show MonthHeader;
import 'class_cards.dart';
import 'class_words.dart';

const classesPath = '/family/classes';

/// What the shell hands over when it opens the page: its scope re-check, and the colour to open in.
class ClassesArgs {
  const ClassesArgs(this.recheckScope, {this.accent});
  final Future<bool> Function(String entryId) recheckScope;
  final MdAccent? accent;
}

/// `/child/:groupId/classes`: finds the key (the one asked for, else the child's first), then shows the page.
class ClassesRoute extends StatefulWidget {
  const ClassesRoute({
    super.key,
    required this.groupId,
    this.entryId,
    this.month,
    this.args,
  });

  final String groupId;
  final String? entryId;

  /// `YYYY-MM` of a notification.
  final String? month;
  final ClassesArgs? args;

  @override
  State<ClassesRoute> createState() => _ClassesRouteState();
}

class _ClassesRouteState extends State<ClassesRoute> {
  late final Future<KeyEntry?> _entry = _find();

  Future<KeyEntry?> _find() async {
    try {
      final groups = await getIt<ChildGroups>().groups();
      final entries = [
        for (final g in groups)
          if (g.groupId == widget.groupId) ...g.entries,
      ];
      return entries.where((e) => e.entryId == widget.entryId).firstOrNull ??
          entries.firstOrNull;
    } on Object {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<KeyEntry?>(
    future: _entry,
    builder: (context, snap) {
      // The brand's green when nobody said whose page it is: from a notification.
      final accent = widget.args?.accent ?? MdAccent.green;
      final e = snap.data;
      final page = Scaffold(
        appBar: MdAppBar(
          title: classesTitle,
          color: accent.color,
          on: accent.on,
        ),
        body: e != null
            ? ClassesBody(
                entry: e,
                month: widget.month,
                recheckScope: widget.args?.recheckScope ?? (_) async => false,
              )
            : snap.connectionState == ConnectionState.done
            ? const Center(child: Text(homeLoadFailed))
            : const Center(child: CircularProgressIndicator()),
      );
      return Theme(
        data: Theme.of(context).brightness == Brightness.dark
            ? MdTheme.dark(accent: accent)
            : MdTheme.light(accent: accent),
        child: page,
      );
    },
  );
}

class _Month implements MonthBody {
  _Month(Map<String, dynamic> json) : body = ClassesMonth.fromJson(json);

  final ClassesMonth body;
  @override
  String get month => body.month;
  @override
  String get today => body.today;
}

/// A month of classes: what was taught in each, its homework, and the ones cancelled, moved or added.
class ClassesBody extends StatefulWidget {
  const ClassesBody({
    super.key,
    required this.entry,
    required this.recheckScope,
    this.month,
  });

  final KeyEntry entry;
  final String? month;
  final Future<bool> Function(String entryId) recheckScope;

  @override
  State<ClassesBody> createState() => _ClassesBodyState();
}

class _ClassesBodyState extends State<ClassesBody> {
  late final _cubit = MonthCubit<_Month>(
    reads: getIt<FamilyReadRepository>(),
    entryId: widget.entry.entryId,
    path: classesPath,
    decode: _Month.new,
    recheckScope: widget.recheckScope,
    initialMonth: widget.month,
  );

  @override
  void dispose() {
    _cubit.close();
    super.dispose();
  }

  @override
  Widget build(
    BuildContext context,
  ) => BlocBuilder<MonthCubit<_Month>, MonthState<_Month>>(
    bloc: _cubit,
    builder: (context, s) {
      final d = s.data?.body;
      final header = MonthHeader(
        month: _cubit.month ?? '',
        canPrev: _cubit.canPrev,
        canNext: _cubit.canNext,
        onPrev: _cubit.prev,
        onNext: _cubit.next,
      );
      return AsyncBody(
        data: d == null
            ? null
            : ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s6),
                children: [
                  TeacherBand(
                    padding: const EdgeInsetsDirectional.fromSTEB(4, 0, 4, 12),
                    child: header,
                  ),
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(
                      MdSpace.s4,
                      MdSpace.s3,
                      MdSpace.s4,
                      0,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: MdSpace.s3,
                      children: [
                        if (s.error != null)
                          StaleBanner(s.fetchedAt, error: homeRefreshFailed),
                        if (d.days.isEmpty)
                          const MdEmptyState(
                            icon: Icons.menu_book_outlined,
                            title: classesEmpty,
                          ),
                        for (final n in d.days) _Class(n),
                      ],
                    ),
                  ),
                ],
              ),
        loading: !s.loaded || s.refreshing || s.rechecking,
        band: 60,
        skeletons: const [96, 96, 96],
        failedTitle: classesLoadFailed,
        leading: s.serverToday == null ? null : header,
        onRefresh: _cubit.refresh,
      );
    },
  );
}

class _Class extends StatelessWidget {
  const _Class(this.note);

  final ClassNote note;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final change = note.change;
    return MdCard(
      key: Key('class-${note.date}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Text(
            longDate(note.date),
            style: MdType.titleM.copyWith(color: c.text),
          ),
          if (change != null)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  change.plan == ClassPlan.extra
                      ? Icons.event_available_outlined
                      : Icons.event_busy_outlined,
                  size: 20,
                  color: c.caution,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    [changeSentence(change), ?change.note].join('\n'),
                    style: MdType.body.copyWith(color: c.text),
                  ),
                ),
              ],
            ),
          if (note.homework != null || note.topic != null) ClassWords(note),
        ],
      ),
    );
  }
}
