import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../core/labels.dart';
import '../../l10n/gen/app_localizations.dart';
import 'lan_cubit.dart';

/// Finds the teacher's exam server, checks it and logs in. Expects a
/// [LanCubit] above it. Shows no money, ever (student trees).
class LanConnectPage extends StatelessWidget {
  const LanConnectPage({super.key, this.onReady});

  /// Called once with the cubit state when a session is open (Task 17 opens the
  /// kiosk from here).
  final void Function(LanState s)? onReady;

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
          onReady?.call(s);
        }
      },
      builder: (context, s) {
        return Scaffold(
          appBar: MdAppBar(title: l.lanTitle, section: MdSection.exam),
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsetsDirectional.all(MdSpace.s5),
              child: _body(context, l, s),
            ),
          ),
        );
      },
    );
  }

  Widget _body(BuildContext context, AppLocalizations l, LanState s) {
    switch (s.phase) {
      case LanPhase.searching:
        return _Busy(
          text: l.lanSearching,
          hint: s.timedOut ? l.lanTimeoutHint : null,
        );
      case LanPhase.verifying:
        return _Busy(text: l.lanVerifying);
      case LanPhase.loggingIn:
      case LanPhase.confirmUnverified:
        return _Busy(text: l.lanLoggingIn);
      case LanPhase.awaitingApproval:
        return _Busy(text: s.otherPhone ? lanOtherPhone : l.lanAwaiting);
      case LanPhase.ready:
        return Center(child: Text(l.lanReady));
      case LanPhase.choosing:
        return ListView(
          children: [
            Text(l.lanPickTitle),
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
        return MdEmptyState(
          title: _problem(l, s.problem ?? LanProblem.network),
          // A teacher-side refusal (blocked, on paper, submitted) is final. A
          // fake server is skipped but not final: the search goes on, and the
          // student can start it again.
          action:
              s.phase == LanPhase.failed || s.problem == LanProblem.fakeServer
              ? MdButton(
                  key: const Key('lan-retry'),
                  label: l.lanRetry,
                  onPressed: () => context.read<LanCubit>().start(),
                )
              : null,
        );
    }
  }
}

class _Busy extends StatelessWidget {
  const _Busy({required this.text, this.hint});
  final String text;
  final String? hint;

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const CircularProgressIndicator(),
        const SizedBox(height: MdSpace.s5),
        Text(text, textAlign: TextAlign.center),
        if (hint != null) ...[
          const SizedBox(height: MdSpace.s3),
          Text(hint!, key: const Key('lan-hint'), textAlign: TextAlign.center),
        ],
      ],
    ),
  );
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
