import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/teacher_theme.dart';
import '../../core/dates.dart';
import '../../core/labels.dart';
import '../../core/marks_text.dart';
import '../exams/exam_row.dart' show examStatusText;

/// Sections shared by the parent and the student home. Nothing in this file
/// touches an amount: the money card lives in `parent_home_view.dart` only.

const homePagePadding = EdgeInsetsDirectional.fromSTEB(
  MdSpace.s4,
  MdSpace.s2,
  MdSpace.s4,
  MdSpace.s6,
);

class HomeScroll extends StatelessWidget {
  const HomeScroll({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    physics: const AlwaysScrollableScrollPhysics(),
    padding: homePagePadding,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) const SizedBox(height: MdSpace.s3),
          children[i],
        ],
      ],
    ),
  );
}

/// The server's `today` as the date header.
class DateHeader extends StatelessWidget {
  const DateHeader(this.today, {super.key});
  final String today;

  @override
  Widget build(BuildContext context) => Text(
    longDate(today),
    key: const Key('home-date'),
    style: MdType.bodyS.copyWith(color: MdColors.of(context).textMuted),
  );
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
    return MdListGroup(
      children: [
        MdListRow(
          leading: TeacherAvatar(teacher, size: 42),
          title: teacher.displayName,
          subtitle: slogan == null || slogan.isEmpty ? null : slogan,
        ),
        if (g != null)
          MdListRow(
            leading: MdIconTile(
              Icons.layers_outlined,
              color: MdColors.of(context).accent,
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
    final c = MdColors.of(context);
    return Expanded(
      child: Semantics(
        label: '${weekdayOf(date)} ${dayMonth(date)}: $label',
        child: Container(
          height: 8,
          margin: const EdgeInsetsDirectional.only(end: 3),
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
    return _SummaryCard(
      key: const Key('home-attendance'),
      title: homeAttendance,
      icon: Icons.fact_check_outlined,
      section: MdSection.attendance,
      done: came,
      total: came + absent,
      note: [
        if (absent > 0) '$absent $attendanceAbsent',
        if (late > 0) '$late $attendanceLate',
      ].join('، '),
      noteIsBad: absent > 0,
      allDone: homeAllPresent,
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
    return _SummaryCard(
      key: const Key('home-homework'),
      title: homeHomework,
      icon: Icons.assignment_outlined,
      section: MdSection.homework,
      done: done,
      total: done + notDone + missing,
      note: [
        if (missing > 0) '$missing $homeworkNotSubmitted',
        if (notDone > 0) '$notDone $homeworkNotDone',
        if (late > 0) '$late $homeworkLate',
      ].join('، '),
      noteIsBad: missing + notDone > 0,
      allDone: homeAllDone,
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

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    super.key,
    required this.title,
    required this.icon,
    required this.section,
    required this.done,
    required this.total,
    required this.note,
    required this.noteIsBad,
    required this.allDone,
    required this.days,
  });
  final String title;
  final IconData icon;
  final MdSection section;
  final int done;
  final int total;
  final String note;
  final bool noteIsBad;
  final String allDone;
  final List<Widget> days;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return MdCard(
      padding: const EdgeInsetsDirectional.fromSTEB(13, 12, 10, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: c.section(section).$1),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MdType.caption.copyWith(color: c.textMuted),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          MdRollingText(
            total == 0 ? '—' : '$done $homeOf $total',
            style: MdType.titleL.copyWith(
              color: c.text,
              fontWeight: FontWeight.w700,
            ),
          ),
          Text(
            total == 0
                ? homeNoSessions
                : note.isEmpty
                ? allDone
                : note,
            maxLines: 2,
            style: MdType.caption.copyWith(
              color: noteIsBad ? c.warn : c.textMuted,
            ),
          ),
          if (days.isNotEmpty) ...[
            const Spacer(),
            const SizedBox(height: 10),
            Row(children: days),
          ],
        ],
      ),
    );
  }
}

/// The latest exam, the first thing a parent asks about: solid in the
/// teacher's colour with the score as the key number.
class LatestExamCard extends StatelessWidget {
  const LatestExamCard(this.exam, {super.key});
  final ExamSummary? exam;

  @override
  Widget build(BuildContext context) {
    final outer = MdColors.of(context);
    final e = exam;
    if (e == null) {
      return const MdListRow(
        leading: MdIconTile(Icons.quiz_outlined, section: MdSection.exam),
        title: homeLatestExam,
        subtitle: homeNoExam,
      );
    }
    final hasScore = e.score != null && e.totalMarks != null;
    return MdCard(
      fill: outer.accent,
      onFill: outer.onAccent,
      padding: const EdgeInsetsDirectional.fromSTEB(16, 13, 16, 16),
      child: Builder(
        builder: (context) {
          final c = MdColors.of(context);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      homeLatestExam,
                      style: MdType.bodyS.copyWith(color: c.text),
                    ),
                  ),
                  if (e.examDate != null)
                    Text(
                      dayMonth(e.examDate!),
                      style: MdType.bodyS.copyWith(color: c.text),
                    ),
                ],
              ),
              Text(e.title, style: MdType.titleM.copyWith(color: c.text)),
              const SizedBox(height: 4),
              if (hasScore) ...[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    MdRollingText(
                      marksLabel(e.score!),
                      key: const Key('home-exam-score'),
                      style: MdType.displayXl.copyWith(
                        color: c.text,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        '$homeOf ${marksLabel(e.totalMarks!)}',
                        style: MdType.titleM.copyWith(color: c.text),
                      ),
                    ),
                    if (e.percent != null)
                      Text(
                        '${percentLabel(e.percent!)}%',
                        style: MdType.titleM.copyWith(color: c.text),
                      ),
                  ],
                ),
                if (e.percent != null) ...[
                  const SizedBox(height: 10),
                  MdProgressBar(
                    value: e.percent! / 100,
                    color: c.text,
                    track: c.outline,
                    height: 9,
                  ),
                ],
              ] else
                MdPill(label: examStatusText(e)),
            ],
          );
        },
      ),
    );
  }
}
