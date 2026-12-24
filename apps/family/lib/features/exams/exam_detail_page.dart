import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/di.dart';
import '../../core/async_body.dart';
import '../../core/dates.dart';
import '../../core/labels.dart';
import '../../core/marks_text.dart';
import '../../core/paper_image_loader.dart';
import '../../data/child_groups.dart';
import '../../data/family_read_repository.dart';
import '../../data/keyring_store.dart';
import 'exam_detail_cubit.dart';
import 'exam_row.dart';
import 'graded_paper_viewer.dart';

/// Extra passed by the exams list when it pushes the detail route: which key
/// the result belongs to and the shell's scope re-check.
class ExamDetailArgs {
  const ExamDetailArgs(this.entryId, this.recheckScope);
  final String entryId;
  final Future<bool> Function(String entryId) recheckScope;
}

/// `/child/:groupId/exam/:examId`: finds the entry, then shows the detail. A
/// deep link without [args] uses the group's parent entry (else its first) and
/// no scope re-check.
class ExamDetailRoute extends StatefulWidget {
  const ExamDetailRoute({
    super.key,
    required this.groupId,
    required this.examId,
    this.args,
  });
  final String groupId;
  final String examId;
  final ExamDetailArgs? args;

  @override
  State<ExamDetailRoute> createState() => _ExamDetailRouteState();
}

class _ExamDetailRouteState extends State<ExamDetailRoute> {
  late final Future<KeyEntry?> _entryFuture = _entry();

  Future<KeyEntry?> _entry() async {
    try {
      final a = widget.args;
      if (a != null) return await getIt<KeyringStore>().byId(a.entryId);
      final groups = await getIt<ChildGroups>().groups();
      final entries = groups
          .where((g) => g.groupId == widget.groupId)
          .expand((g) => g.entries)
          .toList();
      for (final e in entries) {
        if (e.scope == FamilyScope.parent) return e;
      }
      return entries.isEmpty ? null : entries.first;
    } on Object {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<KeyEntry?>(
    future: _entryFuture,
    builder: (context, snap) {
      final e = snap.data;
      if (e == null) {
        return Scaffold(
          appBar: const MdAppBar(title: '', section: MdSection.exam),
          body: snap.connectionState == ConnectionState.done
              ? const Center(child: Text(examGone))
              : const Center(child: CircularProgressIndicator()),
        );
      }
      return ExamDetailPage(
        key: ValueKey('exam/${e.entryId}/${e.scope.wire}/${widget.examId}'),
        entry: e,
        examId: widget.examId,
        groupId: widget.groupId,
        recheckScope: widget.args?.recheckScope ?? (_) async => false,
      );
    },
  );
}

class ExamDetailPage extends StatefulWidget {
  const ExamDetailPage({
    super.key,
    required this.entry,
    required this.examId,
    required this.groupId,
    required this.recheckScope,
  });
  final KeyEntry entry;
  final String examId;
  final String groupId;
  final Future<bool> Function(String entryId) recheckScope;

  @override
  State<ExamDetailPage> createState() => _ExamDetailPageState();
}

class _ExamDetailPageState extends State<ExamDetailPage> {
  late final ExamDetailCubit _cubit;
  var _goneHandled = false;

  @override
  void initState() {
    super.initState();
    _cubit = ExamDetailCubit(
      reads: getIt<FamilyReadRepository>(),
      entryId: widget.entry.entryId,
      examId: widget.examId,
      recheckScope: widget.recheckScope,
    );
  }

  @override
  void dispose() {
    _cubit.close();
    super.dispose();
  }

  void _gone() {
    if (_goneHandled) return;
    _goneHandled = true;
    // The messenger lives above the router, so the note outlives this page.
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(const SnackBar(content: Text(examGone)));
    final router = GoRouter.of(context);
    if (router.canPop()) {
      router.pop();
    } else {
      router.go('/child/${widget.groupId}');
    }
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<ExamDetailCubit, ExamDetailState>(
      bloc: _cubit,
      listener: (context, s) {
        if (s.gone) _gone();
      },
      builder: (context, s) {
        final d = s.detail;
        final body = AsyncBody(
          data: d == null
              ? null
              : _Loaded(
                  d,
                  banner: s.error != null
                      ? StaleBanner(s.fetchedAt, error: homeRefreshFailed)
                      : null,
                  cubit: _cubit,
                ),
          loading: !s.loaded || s.refreshing || s.rechecking || s.gone,
          skeletons: const [120, 200],
          onRefresh: _cubit.refresh,
        );
        return Scaffold(
          appBar: MdAppBar(
            title: d?.summary.title ?? '',
            section: MdSection.exam,
          ),
          body: body,
        );
      },
    );
  }
}

String _marks(Marks? m) => m == null ? '—' : marksLabel(m);

String _kindLabel(ExamAnswer a) => switch (a.kind) {
  FamilyAnswerKind.mcq => examKindMcq,
  FamilyAnswerKind.numeric => examKindNumeric,
  FamilyAnswerKind.essay => examKindEssay,
  FamilyAnswerKind.unknown => '—',
};

class _Loaded extends StatelessWidget {
  const _Loaded(this.d, {required this.cubit, this.banner});
  final ExamDetail d;
  final ExamDetailCubit cubit;
  final Widget? banner;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final e = d.summary;
    final sub = [
      if (e.subject != null && e.subject!.isNotEmpty) e.subject!,
      if (e.examDate != null) fullDate(e.examDate!),
    ].join('، ');
    // A paper marked by hand has a mark and no answers to show: one line says why, so the page does not look broken.
    final handMarked = d.answers.isEmpty && e.score != null;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s6),
      children: [
        _ScoreBand(e, sub: sub),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(
            MdSpace.s4,
            MdSpace.s2,
            MdSpace.s4,
            0,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ?banner,
              if (handMarked && d.gradedPaperUrls.isEmpty)
                Padding(
                  padding: const EdgeInsetsDirectional.only(top: MdSpace.s3),
                  child: Text(
                    examHandMarked,
                    key: const Key('hand-marked'),
                    style: MdType.body.copyWith(color: c.textMuted),
                  ),
                ),
              if (!handMarked) ...[
                Padding(
                  padding: const EdgeInsetsDirectional.only(
                    top: MdSpace.s3,
                    bottom: MdSpace.s2,
                  ),
                  child: Text(
                    examAnswersTitle,
                    style: MdType.titleM.copyWith(color: c.text),
                  ),
                ),
                if (d.answers.isEmpty)
                  Text(
                    examNoAnswers,
                    style: MdType.body.copyWith(color: c.textMuted),
                  )
                else ...[
                  _Tally(d.answers),
                  const SizedBox(height: MdSpace.s3),
                  MdListGroup(
                    children: [
                      for (final (i, a) in d.answers.indexed)
                        _AnswerRow(a, number: a.number ?? i + 1),
                    ],
                  ),
                ],
              ],
              if (d.gradedPaperUrls.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsetsDirectional.only(
                    top: MdSpace.s4,
                    bottom: MdSpace.s2,
                  ),
                  child: Text(
                    examPaperTitle,
                    style: MdType.bodyStrong.copyWith(color: c.text),
                  ),
                ),
                GradedPaperViewer(
                  urls: d.gradedPaperUrls,
                  loader: getIt<PaperImageLoader>(),
                  onForbidden: cubit.refetchPaper,
                  onRetry: cubit.allowRefetch,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// The result on the exam colour: the subject and the day, then the mark in large figures with the percent beside it.
class _ScoreBand extends StatelessWidget {
  const _ScoreBand(this.exam, {required this.sub});
  final ExamSummary exam;
  final String sub;

  @override
  Widget build(BuildContext context) => MdBand(
    section: MdSection.exam,
    child: Builder(
      builder: (context) {
        final c = MdColors.of(context);
        final e = exam;
        final hasScore = e.score != null && e.totalMarks != null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (sub.isNotEmpty)
              Text(sub, style: MdType.body.copyWith(color: c.text)),
            if (hasScore) ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  MediaQuery.withNoTextScaling(
                    child: MarksText(
                      e.score!,
                      e.totalMarks!,
                      style: MdType.hero.copyWith(color: c.text),
                    ),
                  ),
                  const Spacer(),
                  if (e.percent != null)
                    Text(
                      '${percentLabel(e.percent!)}%',
                      style: MdType.headline.copyWith(color: c.text),
                    ),
                ],
              ),
              if (e.percent != null) ...[
                const SizedBox(height: 6),
                MdProgressBar(
                  value: e.percent! / 100,
                  color: c.text,
                  track: c.outline,
                  height: 10,
                ),
              ],
            ] else
              Padding(
                padding: const EdgeInsetsDirectional.only(top: MdSpace.s2),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: MdPill(label: examStatusText(e)),
                ),
              ),
          ],
        );
      },
    ),
  );
}

/// How one question went. An essay that earned some of its marks is neither right nor wrong.
enum _Went { right, part, wrong, blank, waiting }

_Went _went(ExamAnswer a) => switch (a.correct) {
  null => _Went.waiting,
  true => _Went.right,
  false when !a.answered => _Went.blank,
  false when (a.marks?.hundredths ?? 0) > 0 => _Went.part,
  false => _Went.wrong,
};

/// What a parent asks first: how many were right, and which questions to go over again.
class _Tally extends StatelessWidget {
  const _Tally(this.answers);
  final List<ExamAnswer> answers;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    List<int> of(_Went w) => [
      for (final (i, a) in answers.indexed)
        if (_went(a) == w) a.number ?? i + 1,
    ];
    final right = of(_Went.right);
    final part = of(_Went.part);
    final wrong = of(_Went.wrong);
    final blank = of(_Went.blank);
    Widget line(IconData icon, Color tone, String word, List<int> at) =>
        Padding(
          padding: const EdgeInsetsDirectional.symmetric(vertical: 3),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 20, color: tone),
              const SizedBox(width: MdSpace.s2),
              Text(
                '${at.length} $word',
                style: MdType.bodyStrong.copyWith(color: c.text),
              ),
              if (tone != c.ok && at.isNotEmpty) ...[
                const SizedBox(width: MdSpace.s3),
                Expanded(
                  child: Text(
                    '${at.length == 1 ? 'السؤال' : 'الأسئلة'} ${at.join('، ')}',
                    style: MdType.body.copyWith(color: c.textMuted),
                  ),
                ),
              ],
            ],
          ),
        );
    return MdCard(
      key: const Key('exam-tally'),
      padding: const EdgeInsetsDirectional.symmetric(
        horizontal: MdSpace.s4,
        vertical: MdSpace.s3,
      ),
      child: Column(
        children: [
          line(Icons.check_circle_rounded, c.ok, examRightCount, right),
          if (part.isNotEmpty)
            line(Icons.contrast_rounded, c.caution, examPartCount, part),
          if (wrong.isNotEmpty)
            line(Icons.cancel_rounded, c.warn, examWrongCount, wrong),
          if (blank.isNotEmpty)
            line(
              Icons.remove_circle_rounded,
              c.textMuted,
              examBlankCount,
              blank,
            ),
        ],
      ),
    );
  }
}

/// One question of the student's paper: its number on their paper, what it is, how it went and what it earned.
class _AnswerRow extends StatelessWidget {
  const _AnswerRow(this.a, {required this.number});
  final ExamAnswer a;
  final int number;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final went = _went(a);
    final (tone, soft) = switch (went) {
      _Went.right => (c.ok, c.okSoft),
      _Went.part => (c.caution, c.cautionSoft),
      _Went.wrong => (c.warn, c.warnSoft),
      _Went.blank || _Went.waiting => (c.textMuted, c.surfaceSunken),
    };
    final under = switch (went) {
      _Went.waiting => examAwaitingGrading,
      _Went.blank => examBlank,
      _ => null,
    };
    final verdict = switch (went) {
      _Went.right => (Icons.check_rounded, examCorrectLabel),
      _Went.part => (Icons.contrast_rounded, examPartLabel),
      _Went.wrong => (Icons.close_rounded, examWrongLabel),
      _Went.blank || _Went.waiting => null,
    };
    final note = a.note?.trim() ?? '';
    return Padding(
      padding: const EdgeInsetsDirectional.symmetric(
        horizontal: MdSpace.s4,
        vertical: MdSpace.s3,
      ),
      child: Row(
        children: [
          Semantics(
            label: examQuestionLabel(number),
            child: ExcludeSemantics(
              child: Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: soft, shape: BoxShape.circle),
                child: Text(
                  '$number',
                  textScaler: TextScaler.noScaling,
                  style: MdType.bodyStrong.copyWith(color: tone),
                ),
              ),
            ),
          ),
          const SizedBox(width: MdSpace.s3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_kindLabel(a), style: MdType.body.copyWith(color: c.text)),
                if (under != null)
                  Text(
                    under,
                    style: MdType.caption.copyWith(color: c.textMuted),
                  ),
                if (note.isNotEmpty)
                  Text(
                    '$examTeacherNote: $note',
                    style: MdType.bodyS.copyWith(color: c.text),
                  ),
              ],
            ),
          ),
          if (verdict case (final icon, final label))
            Icon(icon, color: tone, semanticLabel: label),
          const SizedBox(width: MdSpace.s3),
          Text(
            '${_marks(a.marks)}/${_marks(a.maxMarks)}',
            // Also with a dash for a mark, «—/5».
            textDirection: TextDirection.ltr,
            style: MdType.bodyStrong.copyWith(color: c.text),
          ),
        ],
      ),
    );
  }
}
