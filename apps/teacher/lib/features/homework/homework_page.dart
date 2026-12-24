import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/permission_gate.dart';
import '../../core/count_label.dart';
import '../../core/day_label.dart';
import '../../data/repos/attendance_repository.dart';
import '../../data/repos/classes_repository.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/homework_repository.dart';
import '../../data/repos/question_bank_repository.dart';
import '../../data/repos/students_repository.dart';
import '../classes/class_log.dart';
import '../classes/class_words.dart';
import '../money/receipt_share.dart' show LinkLauncher;
import '../sessions/session_board.dart';
import '../sessions/state_counts.dart';
import '../whatsapp/whatsapp_routes.dart';
import 'homework_labels.dart';

/// Homework of one group and day, marked like the roll call: what was asked for on top, a line for each student, and
/// everyone left in one tap. Viewing needs `view_homework`; the buttons need `mark_homework` (fail closed).
class HomeworkPage extends StatefulWidget {
  const HomeworkPage({
    super.key,
    required this.homework,
    required this.students,
    required this.groups,
    this.attendance,
    this.classes,
    this.bank,
    this.initialDate,
    this.initialGroupId,
    this.launch,
  });

  final HomeworkAccess homework;

  /// Who came to the class from another group: his homework is looked at too.
  final AttendanceAccess? attendance;
  final StudentsAccess students;
  final GroupsAccess groups;

  /// What classes were about; without it the page only marks.
  final ClassesAccess? classes;
  final QuestionBankAccess? bank;
  final LinkLauncher? launch;

  /// `YYYY-MM-DD`; the tenant's today when null.
  final String? initialDate;

  /// The group to open on.
  final String? initialGroupId;

  @override
  State<HomeworkPage> createState() => _HomeworkPageState();
}

/// A longer group gets a search box.
const _searchFrom = 12;

class _HomeworkPageState
    extends SessionBoardState<HomeworkPage, HomeworkEntry> {
  String _query = '';
  Set<String> _came = const {};
  StreamSubscription<List<AttendanceEntry>>? _cameSub;

  @override
  void boardOpened(String groupId, String date) {
    _cameSub?.cancel();
    _came = const {};
    _cameSub = widget.attendance?.watchSession(groupId, date).listen((l) {
      if (!mounted) return;
      setState(
        () => _came = {
          for (final e in l)
            if (e.row.status != AttendanceStatus.absent) e.row.studentId,
        },
      );
      boardChanged();
    });
  }

  @override
  Set<String> get here => {...super.here, ..._came};

  @override
  void dispose() {
    _cameSub?.cancel();
    super.dispose();
  }

  @override
  GroupsAccess get groupsAccess => widget.groups;
  @override
  StudentsAccess get studentsAccess => widget.students;
  @override
  ClassesAccess? get classesAccess => widget.classes;
  @override
  QuestionBankAccess? get bankAccess => widget.bank;
  @override
  LinkLauncher? get launcher => widget.launch;
  @override
  String? get initialDate => widget.initialDate;
  @override
  String? get initialGroupId => widget.initialGroupId;
  @override
  MdSection get daySection => MdSection.homework;
  @override
  Future<String> readToday() => widget.homework.today();
  @override
  Stream<List<HomeworkEntry>> watchMarks(String groupId, String date) =>
      widget.homework.watchSession(groupId, date);
  @override
  String studentIdOf(HomeworkEntry entry) => entry.row.studentId;

  Future<void> _toggle(StudentRow s, HomeworkStatus status) => run(() async {
    final g = groupId!;
    final d = date!;
    if (marks[s.id]?.row.status == status) {
      await widget.homework.clear(studentId: s.id, groupId: g, date: d);
    } else {
      await widget.homework.mark(
        studentId: s.id,
        groupId: g,
        date: d,
        status: status,
      );
    }
  });

  /// Everyone not marked yet, in one tap: the rest did it, or the rest did not.
  Future<void> _markRest(HomeworkStatus status) async {
    final done = <String>[];
    // Read again before the first mark: the day can have moved on.
    late String g, d;
    await run(() async {
      g = groupId!;
      d = date!;
      for (final s in [...roster]) {
        if (marks.containsKey(s.id)) continue;
        await widget.homework.mark(
          studentId: s.id,
          groupId: g,
          date: d,
          status: status,
        );
        done.add(s.id);
      }
    });
    if (done.isEmpty || !mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        mdActionSnackBar(
          key: const Key('restDone'),
          above: kBoardActionsHeight,
          message: status == HomeworkStatus.done
              ? 'اتسجّل إن ${done.length} عملوه'
              : 'اتسجّل إن ${done.length} ماعملوش',
          action: SnackBarAction(
            label: 'تراجع',
            onPressed: () => run(() async {
              for (final id in done) {
                await widget.homework.clear(studentId: id, groupId: g, date: d);
              }
            }),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    if (!context.can(kViewHomework)) {
      return const Center(
        child: MdEmptyState(
          title: 'مش متاح ليك',
          body: 'معندكش صلاحية تشوف الواجب.',
        ),
      );
    }
    final c = MdColors.of(context);
    final canMark = context.can(kMarkHomework);
    final canLog = widget.classes != null && context.can(kLogClass);
    final g = group, d = date;
    final hue = g == null ? MdAccent.cyan : groupAccent(g.color, g.id);
    final missing = roster.where((s) => !marks.containsKey(s.id)).length;
    int marked(HomeworkStatus status) =>
        roster.where((s) => marks[s.id]?.row.status == status).length;
    final missed =
        marked(HomeworkStatus.notDone) + marked(HomeworkStatus.notSubmitted);
    final due = d == null ? null : lastBefore(classDays, d).homework;
    final shown = [
      for (final s in roster)
        if (studentMatches(s, _query)) s,
    ];
    return Column(
      children: [
        MdHeader(
          title: g?.name ?? 'الواجب',
          subtitle: g == null
              ? null
              : missing == 0
              ? 'تسجيل الواجب'
              : 'تسجيل الواجب، لسه ${studentsAr(missing)}',
          color: hue.color,
          on: hue.on,
          below: groups.isEmpty ? null : Builder(builder: buildDayStepper),
          overlap: groups.isEmpty
              ? null
              : StateCounts(raised: true, [
                  for (final s in kHomeworkStatuses)
                    (
                      key: Key('count:${s.wire}'),
                      label: homeworkLabelAr(s),
                      icon: homeworkIcon(s),
                      n: marked(s),
                      ink: homeworkInk(c, s),
                      fill: homeworkFill(c, s).$1,
                    ),
                ], rest: missing),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsetsDirectional.only(top: 14, bottom: 16),
            children: [
              if (groups.isEmpty)
                const MdEmptyState(
                  icon: Icons.layers_outlined,
                  title: 'مفيش مجموعات',
                  body: 'ضيف مجموعة الأول عشان تسجّل الواجب.',
                )
              else ...[
                if (dateError != null) buildDateError(context),
                if (groups.length > 1) ...[
                  buildGroupChips(),
                  const SizedBox(height: MdSpace.s3),
                ],
                if (classGone) buildClassNotice(context),
                if (due != null)
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(
                      16,
                      0,
                      16,
                      12,
                    ),
                    child: MdCard(
                      key: const Key('dueHomework'),
                      child: LabelledWords(
                        'المطلوب، من حصة ${dayLabelAr(due.date)}',
                        due.homework!,
                      ),
                    ),
                  ),
                if (roster.isEmpty)
                  const MdEmptyState(
                    icon: Icons.people_outline_rounded,
                    title: 'المجموعة لسه من غير طلاب',
                    body: 'ضيف طلاب للمجموعة الأول.',
                  )
                else ...[
                  if (roster.length > _searchFrom)
                    Padding(
                      padding: const EdgeInsetsDirectional.fromSTEB(
                        MdSpace.s4,
                        0,
                        MdSpace.s4,
                        MdSpace.s3,
                      ),
                      child: MdSearchField(
                        key: const Key('search'),
                        hint: 'الاسم أو الموبايل أو الكود',
                        onChanged: (v) => setState(() => _query = v),
                      ),
                    ),
                  if (shown.isEmpty)
                    const MdEmptyState(
                      icon: Icons.search_off_rounded,
                      title: 'مفيش طالب بالاسم ده في المجموعة',
                    )
                  else
                    Padding(
                      padding: const EdgeInsetsDirectional.symmetric(
                        horizontal: MdSpace.s4,
                      ),
                      child: MdListGroup(
                        children: [
                          for (final s in shown)
                            _StudentRow(
                              student: s,
                              entry: marks[s.id],
                              canMark: canMark,
                              busy: busy,
                              onTap: (status) => _toggle(s, status),
                            ),
                        ],
                      ),
                    ),
                  if (outside case final others when others.isNotEmpty)
                    Padding(
                      padding: const EdgeInsetsDirectional.fromSTEB(
                        MdSpace.s4,
                        MdSpace.s3,
                        MdSpace.s4,
                        0,
                      ),
                      child: MdListGroup(
                        key: const Key('guests'),
                        children: [
                          for (final s in others)
                            _StudentRow(
                              student: s,
                              entry: marks[s.id],
                              note: fromAr(s),
                              canMark: canMark,
                              busy: busy,
                              onTap: (status) => _toggle(s, status),
                            ),
                        ],
                      ),
                    ),
                  if (g != null && widget.classes != null)
                    Padding(
                      padding: const EdgeInsetsDirectional.fromSTEB(
                        16,
                        14,
                        16,
                        0,
                      ),
                      child: ClassLogCard(
                        key: const Key('classLog'),
                        day: classDay?.row,
                        pending: classDay?.pending ?? false,
                        onWrite: canLog ? writeLog : null,
                      ),
                    ),
                ],
              ],
            ],
          ),
        ),
        if (canMark && roster.isNotEmpty)
          _Actions(
            rest: missing == 0 ? null : (busy ? (_) {} : _markRest),
            some: missing < roster.length,
            // Whoever marks the ones who did it leaves out the others, and the other way round.
            restDid: marked(HomeworkStatus.done) == 0,
            missed: missed,
            onTell:
                missed == 0 || missing > 0 || !context.can(kWhatsAppPermission)
                ? null
                : () => context.push(
                    sendRoute(SendTo.homework, groupId: groupId, date: date),
                  ),
            onLog: canLog && missing == 0 && logEmpty ? writeLog : null,
          ),
      ],
    );
  }
}

/// Marking until everyone is marked; then writing to the parents of the ones who did not do it, and the next homework.
class _Actions extends StatelessWidget {
  const _Actions({
    required this.rest,
    required this.some,
    required this.restDid,
    required this.missed,
    required this.onTell,
    required this.onLog,
  });

  /// Marks everyone left; null when nobody is.
  final void Function(HomeworkStatus status)? rest;

  /// Some are marked already: the buttons are about the rest.
  final bool some;

  /// The rest are likely the ones who did it, so that button leads.
  final bool restDid;
  final int missed;
  final VoidCallback? onTell;
  final VoidCallback? onLog;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final rest = this.rest, tell = onTell, log = onLog;
    final who = some ? 'الباقي' : 'الكل';
    Widget restButton(HomeworkStatus status, {required bool lead}) {
      final did = status == HomeworkStatus.done;
      return Expanded(
        child: MdButton(
          key: Key(did ? 'restDid' : 'restMissed'),
          label: did ? '$who عمله' : '$who ماعملوش',
          kind: lead ? MdButtonKind.primary : MdButtonKind.ghost,
          expand: true,
          onPressed: () => rest!(status),
        ),
      );
    }

    final buttons = [
      if (rest != null) ...[
        if (some) restButton(HomeworkStatus.notDone, lead: !restDid),
        restButton(HomeworkStatus.done, lead: restDid || !some),
      ] else ...[
        if (tell != null)
          Expanded(
            child: MdButton(
              key: const Key('tellMissed'),
              label: 'بلّغ أهل اللي ماعملوش ($missed)',
              icon: Icons.chat_outlined,
              expand: true,
              onPressed: tell,
            ),
          ),
        if (log != null && tell != null)
          IconButton(
            key: const Key('openLog'),
            tooltip: 'الشرح والواجب',
            iconSize: 28,
            color: c.primary,
            onPressed: log,
            icon: const Icon(Icons.menu_book_outlined),
          )
        else if (log != null)
          Expanded(
            child: MdButton(
              key: const Key('openLog'),
              label: 'اكتب واجب المرة الجاية',
              icon: Icons.menu_book_outlined,
              expand: true,
              onPressed: log,
            ),
          ),
      ],
    ];
    if (buttons.isEmpty) return const SizedBox.shrink();
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.hairline)),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 16, 10),
        child: Row(spacing: 10, children: buttons),
      ),
    );
  }
}

class _StudentRow extends StatelessWidget {
  const _StudentRow({
    required this.student,
    required this.entry,
    this.note,
    required this.canMark,
    required this.busy,
    required this.onTap,
  });

  final StudentRow student;
  final HomeworkEntry? entry;

  /// Where he is from, when it is not this group.
  final String? note;
  final bool canMark;
  final bool busy;
  final void Function(HomeworkStatus status) onTap;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final current = entry?.row.status;
    final at = current == null ? -1 : kHomeworkStatuses.indexOf(current);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(14, 8, 10, 8),
      child: Row(
        children: [
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        student.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: MdType.bodyStrong.copyWith(
                          color: c.text,
                          height: 1.3,
                        ),
                      ),
                      if (note != null)
                        Text(
                          note!,
                          style: MdType.caption.copyWith(color: c.text),
                        ),
                    ],
                  ),
                ),
                if (entry?.pending ?? false) ...[
                  const SizedBox(width: 5),
                  Icon(
                    Icons.cloud_upload_outlined,
                    size: 14,
                    color: c.textMuted,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (canMark)
            MdToggle(
              index: at < 0 ? null : at,
              onTap: busy ? null : (i) => onTap(kHomeworkStatuses[i]),
              options: [
                for (final s in kHomeworkStatuses)
                  MdToggleOption(
                    key: Key('mark:${student.id}:${s.wire}'),
                    icon: homeworkIcon(s),
                    label: homeworkLabelAr(s),
                    fill: homeworkFill(c, s).$1,
                    on: homeworkFill(c, s).$2,
                  ),
              ],
            )
          else
            MdPill(
              label: current == null ? 'لسه' : homeworkLabelAr(current),
              tone: current == null
                  ? MdPillTone.neutral
                  : homeworkTone(current),
            ),
        ],
      ),
    );
  }
}
