import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/teacher_theme.dart';
import '../../core/dates.dart';
import '../../core/labels.dart';
import '../../core/marks_text.dart';
import '../exams/exam_row.dart' show examStatusText;
import '../shell/shell_cubit.dart' show ShellTab;
import '../shell/shell_links.dart';

/// Sections shared by the parent and the student home. Nothing in this file
/// touches an amount: the money card lives in `parent_home_view.dart` only.

/// The page of the home tab: a [band] that carries on from the shell's header, then the cards.
class HomeScroll extends StatelessWidget {
  const HomeScroll({super.key, required this.band, required this.children});
  final Widget band;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    physics: const AlwaysScrollableScrollPhysics(),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        band,
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(
            MdSpace.s4,
            MdSpace.s3,
            MdSpace.s4,
            MdSpace.s6,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const AppUpdateNotice(
                padding: EdgeInsets.only(bottom: MdSpace.s3),
              ),
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) const SizedBox(height: MdSpace.s3),
                children[i],
              ],
            ],
          ),
        ),
      ],
    ),
  );
}

/// The top of the home, on the teacher's colour: the server's `today`, then what a parent asks about first, the latest
/// exam, with the mark in large figures.
class HomeBand extends StatelessWidget {
  const HomeBand({super.key, required this.today, required this.exam});
  final String today;
  final ExamSummary? exam;

  @override
  Widget build(BuildContext context) {
    final e = exam;
    final links = ShellLinks.of(context);
    return TeacherBand(
      child: Builder(
        builder: (context) {
          final on = MdColors.of(context).text;
          final small = MdType.bodyS.copyWith(color: on);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(longDate(today), key: const Key('home-date'), style: small),
              const SizedBox(height: MdSpace.s3),
              if (e == null)
                Text(homeNoExam, style: MdType.titleL.copyWith(color: on))
              else
                InkWell(
                  key: const Key('home-exam'),
                  borderRadius: BorderRadius.circular(MdRadius.lg),
                  onTap: links == null
                      ? null
                      : () => links.openTab(ShellTab.exams),
                  child: _LatestExam(e),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _LatestExam extends StatelessWidget {
  const _LatestExam(this.exam);
  final ExamSummary exam;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final e = exam;
    final title = MdType.titleL.copyWith(color: c.text);
    final hasScore = e.score != null && e.totalMarks != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          e.examDate == null
              ? homeLatestExam
              : '$homeLatestExam، ${dayMonth(e.examDate!)}',
          style: MdType.bodyS.copyWith(
            color: c.text,
            fontWeight: FontWeight.w700,
          ),
        ),
        Text(e.title, style: title),
        if (hasScore) ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              MediaQuery.withNoTextScaling(
                child: MdRollingText(
                  marksLabel(e.score!),
                  key: const Key('home-exam-score'),
                  style: MdType.clock.copyWith(
                    color: c.text,
                    fontSize: 72,
                    height: 1.15,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '$homeOf ${marksLabel(e.totalMarks!)}',
                  style: title,
                ),
              ),
              if (e.percent != null)
                Text('${percentLabel(e.percent!)}%', style: title),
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
  }
}

/// Who teaches, in which group, and when: one card.
class TeacherCard extends StatelessWidget {
  const TeacherCard({super.key, required this.teacher, required this.student});
  final TeacherBrand teacher;
  final FamilyStudent student;

  @override
  Widget build(BuildContext context) {
    final g = student.group;
    final slots = g?.schedule ?? student.privateSchedule ?? const [];
    final slogan = teacher.slogan;
    final c = MdColors.of(context);
    final links = ShellLinks.of(context);
    return MdListGroup(
      children: [
        MdListRow(
          leading: TeacherAvatar(teacher, size: 42),
          title: teacher.displayName,
          subtitle: slogan == null || slogan.isEmpty ? null : slogan,
          trailing: links == null
              ? null
              : Icon(Icons.chevron_right_rounded, color: c.textMuted, size: 22),
          onTap: links?.openTeacher,
        ),
        if (g != null)
          MdListRow(
            leading: MdIconTile(
              Icons.layers_outlined,
              color: c.accent,
              size: 42,
            ),
            title: g.name,
            subtitle: (g.subject ?? '').isEmpty ? homeGroupTitle : g.subject,
          ),
        for (final s in slots)
          MdListRow(
            leading: const MdIconTile(
              Icons.schedule_rounded,
              section: MdSection.attendance,
              size: 42,
            ),
            title: '${weekdayName(s.day)} ${time12(s.time)}',
            subtitle: [
              '${s.durationMinutes} $homeMinutes',
              if ((s.location ?? '').isNotEmpty) s.location!,
            ].join('، '),
          ),
      ],
    );
  }
}

/// Arabic only: an unknown status is `غير معروف`, never the wire text.
String attendanceLabel(FamilyAttendanceStatus s) => switch (s) {
  FamilyAttendanceStatus.present => attendancePresent,
  FamilyAttendanceStatus.late => attendanceLate,
  FamilyAttendanceStatus.absent => attendanceAbsent,
  FamilyAttendanceStatus.unknown => genericUnknown,
};

String homeworkLabel(FamilyHomeworkStatus s) => switch (s) {
  FamilyHomeworkStatus.done => homeworkDone,
  FamilyHomeworkStatus.notDone => homeworkNotDone,
  FamilyHomeworkStatus.late => homeworkLate,
  FamilyHomeworkStatus.notSubmitted => homeworkNotSubmitted,
  FamilyHomeworkStatus.unknown => genericUnknown,
};

MdPillTone homeworkTone(FamilyHomeworkStatus s) => switch (s) {
  FamilyHomeworkStatus.done => MdPillTone.ok,
  FamilyHomeworkStatus.late => MdPillTone.caution,
  FamilyHomeworkStatus.notDone ||
  FamilyHomeworkStatus.notSubmitted => MdPillTone.warn,
  FamilyHomeworkStatus.unknown => MdPillTone.neutral,
};

/// A short bar per day, the newest at the end; the colour is the day's state
/// and the label says it in words.
class _Day extends StatelessWidget {
  const _Day({
    super.key,
    required this.date,
    required this.label,
    required this.tone,
  });
  final String date;
  final String label;
  final MdPillTone tone;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context).paper;
    return Expanded(
      child: Semantics(
        label: '${weekdayOf(date)} ${dayMonth(date)}: $label',
        child: Container(
          height: 8,
          decoration: BoxDecoration(
            color: switch (tone) {
              MdPillTone.ok => c.ok,
              MdPillTone.caution => c.cautionFill,
              MdPillTone.warn => c.warnFill,
              _ => c.idle,
            },
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      ),
    );
  }
}

class AttendanceCard extends StatelessWidget {
  const AttendanceCard(this.summary, {super.key});
  final AttendanceSummary summary;

  @override
  Widget build(BuildContext context) {
    int n(FamilyAttendanceStatus s) => summary.counts[s] ?? 0;
    final late = n(FamilyAttendanceStatus.late);
    final absent = n(FamilyAttendanceStatus.absent);
    final came = n(FamilyAttendanceStatus.present) + late;
    return _MonthBlock(
      key: const Key('home-attendance'),
      title: homeAttendance,
      section: MdSection.attendance,
      tab: ShellTab.attendance,
      done: came,
      total: came + absent,
      note: [
        if (absent > 0) '$absent $attendanceAbsent',
        if (late > 0) '$late $attendanceLate',
      ].join('، '),
      allDone: homeAllPresent,
      none: homeNoSessions,
      days: [
        for (final d in _byDate(summary.lastDays, (d) => d.date))
          _Day(
            key: Key('last-day-attendance-${d.date}'),
            date: d.date,
            label: attendanceLabel(d.status),
            tone: attendanceTone(d.statusRaw),
          ),
      ],
    );
  }
}

class HomeworkCard extends StatelessWidget {
  const HomeworkCard(this.summary, {super.key});
  final HomeworkSummary summary;

  @override
  Widget build(BuildContext context) {
    int n(FamilyHomeworkStatus s) => summary.counts[s] ?? 0;
    final late = n(FamilyHomeworkStatus.late);
    final notDone = n(FamilyHomeworkStatus.notDone);
    final missing = n(FamilyHomeworkStatus.notSubmitted);
    final done = n(FamilyHomeworkStatus.done) + late;
    return _MonthBlock(
      key: const Key('home-homework'),
      title: homeHomework,
      section: MdSection.homework,
      tab: ShellTab.homework,
      done: done,
      total: done + notDone + missing,
      note: [
        if (missing > 0) '$missing $homeworkNotSubmitted',
        if (notDone > 0) '$notDone $homeworkNotDone',
        if (late > 0) '$late $homeworkLate',
      ].join('، '),
      allDone: homeAllDone,
      none: homeNoHomework,
      days: [
        for (final d in _byDate(summary.lastDays, (d) => d.date))
          _Day(
            key: Key('last-day-homework-${d.date}'),
            date: d.date,
            label: homeworkLabel(d.status),
            tone: homeworkTone(d.status),
          ),
      ],
    );
  }
}

List<T> _byDate<T>(List<T> days, String Function(T) date) =>
    [...days]..sort((a, b) => date(a).compareTo(date(b)));

/// Attendance beside homework, the same height.
class MonthCards extends StatelessWidget {
  const MonthCards({
    super.key,
    required this.attendance,
    required this.homework,
  });
  final AttendanceSummary attendance;
  final HomeworkSummary homework;

  @override
  Widget build(BuildContext context) => IntrinsicHeight(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: AttendanceCard(attendance)),
        const SizedBox(width: MdSpace.s3),
        Expanded(child: HomeworkCard(homework)),
      ],
    ),
  );
}

/// One count of the month on a solid block in its section's colour, with a bar per day at its foot; a tap opens its tab.
class _MonthBlock extends StatelessWidget {
  const _MonthBlock({
    super.key,
    required this.title,
    required this.section,
    required this.tab,
    required this.done,
    required this.total,
    required this.note,
    required this.allDone,
    required this.none,
    required this.days,
  });
  final String title;
  final MdSection section;
  final ShellTab tab;
  final int done;
  final int total;
  final String note;
  final String allDone;
  final String none;
  final List<Widget> days;

  @override
  Widget build(BuildContext context) {
    final links = ShellLinks.of(context);
    return MdBlock(
      section: section,
      label: title,
      stretch: true,
      value: MdRollingText(total == 0 ? '—' : '$done $homeOf $total'),
      note: total == 0
          ? none
          : note.isEmpty
          ? allDone
          : note,
      onTap: links == null ? null : () => links.openTab(tab),
      below: days.isEmpty ? null : OnPaperStrip(children: days),
    );
  }
}

/// A slip of white paper on a solid block, for bars in the state colours.
class OnPaperStrip extends StatelessWidget {
  const OnPaperStrip({super.key, required this.children});

  /// Each one an [Expanded].
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(5),
    decoration: BoxDecoration(
      color: MdColors.of(context).paper.surface,
      borderRadius: BorderRadius.circular(9),
    ),
    child: Row(
      children: [
        for (final (i, w) in children.indexed) ...[
          if (i > 0) const SizedBox(width: 3),
          w,
        ],
      ],
    ),
  );
}
