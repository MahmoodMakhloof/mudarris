import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../core/labels.dart';
import '../../data/keyring_store.dart';
import '../../l10n/gen/app_localizations.dart';
import 'lan_cubit.dart';

/// Finds the teacher's exam server, checks it and logs in. Expects a
/// [LanCubit] above it. Shows no money, ever (student trees).
class LanConnectPage extends StatefulWidget {
  const LanConnectPage({super.key, this.onReady});

  /// Called once with the cubit state when a session is open (Task 17 opens the
  /// kiosk from here).
  final void Function(LanState s)? onReady;

  @override
  State<LanConnectPage> createState() => _LanConnectPageState();
}

class _LanConnectPageState extends State<LanConnectPage>
    with WidgetsBindingObserver {
  /// The student left for the phone's list of networks, or the app was away.
  bool _away = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back from joining the teacher's network: the search was listening on the old one, so it starts over on this one.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _away = true;
    if (state != AppLifecycleState.resumed || !_away) return;
    _away = false;
    final cubit = context.read<LanCubit>();
    if (cubit.state.phase == LanPhase.searching) cubit.start();
  }

  void _openNetworks() {
    _away = true;
    context.read<LanCubit>().openNetworks();
  }

  String _problem(AppLocalizations l, LanProblem p) => switch (p) {
    LanProblem.fakeServer => l.lanFakeServer,
    LanProblem.staleCredentials => l.lanUnknownVersion,
    LanProblem.unreachable => l.lanUnreachable,
    LanProblem.badTicket => l.lanBadTicket,
    LanProblem.examNotRunning => l.lanExamNotRunning,
    LanProblem.rateLimited => l.lanRateLimited,
    LanProblem.network => l.lanNetwork,
    LanProblem.alreadyInExam => lanAlreadyInExam,
    LanProblem.blocked => lanBlocked,
    LanProblem.onPaper => lanOnPaper,
    LanProblem.alreadySubmitted => lanAlreadySubmitted,
    LanProblem.rejected => lanRejected,
  };

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return BlocConsumer<LanCubit, LanState>(
      listenWhen: (a, b) => a.phase != b.phase,
      listener: (context, s) {
        if (s.phase == LanPhase.confirmUnverified) {
          confirmUnverifiedServer(context).then((ok) {
            if (!context.mounted) return;
            final cubit = context.read<LanCubit>();
            if (ok == true) {
              cubit.confirmUnverified();
            } else {
              cubit
                ..cancel()
                ..start();
            }
          });
        } else if (s.phase == LanPhase.ready) {
          widget.onReady?.call(s);
        }
      },
      builder: (context, s) {
        return Scaffold(
          appBar: MdAppBar(title: l.lanTitle, section: MdSection.exam),
          body: SafeArea(child: _body(context, l, s)),
        );
      },
    );
  }

  Widget _body(BuildContext context, AppLocalizations l, LanState s) {
    switch (s.phase) {
      case LanPhase.searching:
        return _OnTheWay(
          step: 0,
          title: l.lanSearching,
          under: _JoinCard(
            hint: s.timedOut ? l.lanTimeoutHint : null,
            onOpen: _openNetworks,
            onAgain: () => context.read<LanCubit>().start(),
          ),
        );
      case LanPhase.verifying:
        return _OnTheWay(step: 1, title: l.lanVerifying);
      case LanPhase.loggingIn:
      case LanPhase.confirmUnverified:
        return _OnTheWay(step: 2, title: l.lanLoggingIn, who: s.entry);
      case LanPhase.awaitingApproval:
        return _OnTheWay(
          step: 2,
          title: l.lanAwaiting,
          body: s.otherPhone ? lanOtherPhone : lanKeepOpen,
          who: s.entry,
        );
      case LanPhase.ready:
        return _OnTheWay(step: 3, title: l.lanReady);
      case LanPhase.choosing:
        return ListView(
          padding: const EdgeInsetsDirectional.all(MdSpace.s5),
          children: [
            Text(
              l.lanPickTitle,
              style: MdType.titleL.copyWith(color: MdColors.of(context).text),
            ),
            const SizedBox(height: MdSpace.s4),
            for (final e in s.choices)
              Padding(
                padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s3),
                child: MdButton(
                  key: Key('lan-choice-${e.entryId}'),
                  label: '${e.studentName} · ${e.tenantName}',
                  kind: MdButtonKind.secondary,
                  expand: true,
                  onPressed: () => context.read<LanCubit>().choose(e),
                ),
              ),
          ],
        );
      case LanPhase.refused:
      case LanPhase.failed:
        return Center(
          child: SingleChildScrollView(
            child: MdEmptyState(
              icon: _problemIcon(s.problem ?? LanProblem.network),
              section: MdSection.exam,
              title: _problem(l, s.problem ?? LanProblem.network),
              // A teacher-side refusal (blocked, on paper, submitted) is final. A
              // fake server is skipped but not final: the search goes on, and the
              // student can start it again.
              action:
                  s.phase == LanPhase.failed ||
                      s.problem == LanProblem.fakeServer
                  ? MdButton(
                      key: const Key('lan-retry'),
                      label: l.lanRetry,
                      onPressed: () => context.read<LanCubit>().start(),
                    )
                  : null,
            ),
          ),
        );
    }
  }
}

IconData _problemIcon(LanProblem p) => switch (p) {
  LanProblem.fakeServer => Icons.gpp_bad_outlined,
  LanProblem.unreachable || LanProblem.network => Icons.wifi_off_rounded,
  LanProblem.staleCredentials ||
  LanProblem.badTicket => Icons.cloud_download_outlined,
  LanProblem.examNotRunning ||
  LanProblem.rateLimited => Icons.hourglass_empty_rounded,
  LanProblem.alreadyInExam => Icons.phonelink_lock_rounded,
  LanProblem.blocked || LanProblem.rejected => Icons.front_hand_outlined,
  LanProblem.onPaper => Icons.description_outlined,
  LanProblem.alreadySubmitted => Icons.task_alt_rounded,
};

/// The way in: what is going on now, then the three steps with the ones already behind the student ticked. The same
/// words and the same calm page the browser shows, so nobody thinks the phone is stuck.
class _OnTheWay extends StatelessWidget {
  const _OnTheWay({
    required this.step,
    required this.title,
    this.body,
    this.who,
    this.under,
  });

  /// The step going on (0..2); 3 when all are done.
  final int step;
  final String title;
  final String? body;
  final KeyEntry? who;
  final Widget? under;

  static const _steps = [lanStepFind, lanStepCheck, lanStepApprove];

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsetsDirectional.all(MdSpace.s5),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: SizedBox(
                width: 56,
                height: 56,
                child: step >= _steps.length
                    ? Icon(Icons.check_circle_rounded, size: 56, color: c.ok)
                    : CircularProgressIndicator(
                        strokeWidth: 5,
                        color: c.exam,
                        backgroundColor: c.examSoft,
                      ),
              ),
            ),
            const SizedBox(height: MdSpace.s5),
            Semantics(
              liveRegion: true,
              child: Text(
                title,
                textAlign: TextAlign.center,
                style: MdType.titleL.copyWith(color: c.text),
              ),
            ),
            if (body != null) ...[
              const SizedBox(height: MdSpace.s2),
              Text(
                body!,
                textAlign: TextAlign.center,
                style: MdType.body.copyWith(color: c.textMuted),
              ),
            ],
            if (who != null) ...[
              const SizedBox(height: MdSpace.s3),
              Center(
                child: MdPill(label: '${who!.studentName}، ${who!.tenantName}'),
              ),
            ],
            const SizedBox(height: MdSpace.s5),
            MdCard(
              padding: const EdgeInsetsDirectional.symmetric(
                horizontal: MdSpace.s4,
                vertical: MdSpace.s2,
              ),
              child: Column(
                children: [
                  for (final (i, s) in _steps.indexed)
                    _Step(
                      label: s,
                      number: i + 1,
                      done: i < step,
                      now: i == step,
                    ),
                ],
              ),
            ),
            if (under != null) ...[const SizedBox(height: MdSpace.s3), under!],
          ],
        ),
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({
    required this.label,
    required this.number,
    required this.done,
    required this.now,
  });

  final String label;
  final int number;
  final bool done;
  final bool now;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final (fill, ink) = done
        ? (c.okSoft, c.ok)
        : now
        ? (c.exam, c.surface)
        : (c.surfaceSunken, c.textMuted);
    return Padding(
      padding: const EdgeInsetsDirectional.symmetric(vertical: MdSpace.s2),
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
            child: done
                ? Icon(Icons.check_rounded, size: 18, color: ink)
                : Text(
                    '$number',
                    textScaler: TextScaler.noScaling,
                    style: MdType.label.copyWith(color: ink),
                  ),
          ),
          const SizedBox(width: MdSpace.s3),
          Expanded(
            child: Text(
              label,
              style: (now ? MdType.bodyStrong : MdType.body).copyWith(
                color: now ? c.text : c.textMuted,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The one thing the student does themselves: join the teacher's network. After half a minute with nothing heard, the
/// likeliest reason is said and the search can be started again.
class _JoinCard extends StatelessWidget {
  const _JoinCard({
    required this.hint,
    required this.onOpen,
    required this.onAgain,
  });

  final String? hint;
  final VoidCallback onOpen;
  final VoidCallback onAgain;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return MdCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.wifi_rounded, color: c.exam),
              const SizedBox(width: MdSpace.s2),
              Expanded(
                child: Text(
                  lanJoinTitle,
                  style: MdType.bodyStrong.copyWith(color: c.text),
                ),
              ),
            ],
          ),
          const SizedBox(height: MdSpace.s1),
          Text(lanJoinBody, style: MdType.body.copyWith(color: c.textMuted)),
          if (hint != null) ...[
            const SizedBox(height: MdSpace.s2),
            Text(
              hint!,
              key: const Key('lan-hint'),
              style: MdType.bodyStrong.copyWith(color: c.warn),
            ),
          ],
          const SizedBox(height: MdSpace.s3),
          MdButton(
            key: const Key('lan-open-wifi'),
            label: lanOpenWifi,
            icon: Icons.wifi_rounded,
            kind: MdButtonKind.secondary,
            expand: true,
            onPressed: onOpen,
          ),
          if (hint != null) ...[
            const SizedBox(height: MdSpace.s2),
            MdButton(
              key: const Key('lan-again'),
              label: lanSearchAgain,
              kind: MdButtonKind.ghost,
              expand: true,
              onPressed: onAgain,
            ),
          ],
        ],
      ),
    );
  }
}

/// The unverified-server confirmation. A root-navigator dialog that closes with
/// its own builder context, never the page's (the page sits in a go_router
/// shell). The note says the login no longer exposes the ticket (P4-15b).
Future<bool?> confirmUnverifiedServer(BuildContext context) {
  final l = AppLocalizations.of(context);
  return showDialog<bool>(
    context: context,
    barrierColor: MdColors.of(context).scrim,
    builder: (dialogContext) => Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(MdSpace.s6),
      child: MdDialog(
        title: l.lanUnverifiedTitle,
        body: l.lanUnverifiedBody,
        actions: [
          MdButton(
            key: const Key('lan-unverified-cancel'),
            label: l.lanUnverifiedCancel,
            kind: MdButtonKind.ghost,
            onPressed: () => Navigator.of(dialogContext).pop(false),
          ),
          MdButton(
            key: const Key('lan-unverified-continue'),
            label: l.lanUnverifiedContinue,
            onPressed: () => Navigator.of(dialogContext).pop(true),
          ),
        ],
      ),
    ),
  );
}
