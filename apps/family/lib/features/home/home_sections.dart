import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/teacher_theme.dart';
import '../../core/dates.dart';
import '../../core/labels.dart';
import '../../core/marks_text.dart';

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

class TeacherHero extends StatelessWidget {
  const TeacherHero({super.key, required this.teacher, required this.student});
  final TeacherBrand teacher;
  final FamilyStudent student;

  @override
  Widget build(BuildContext context) {
    return MdCard(
      inverse: true,
      child: Builder(
        builder: (context) {
          final c = MdColors.of(context);
          final slogan = teacher.slogan;
          return Row(
            children: [
              TeacherAvatar(teacher, size: 52),
              const SizedBox(width: MdSpace.s3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      teacher.displayName,
                      style: MdType.titleM.copyWith(color: c.text),
                    ),
                    if (slogan != null && slogan.isNotEmpty)
                      Text(
                        slogan,
                        style: MdType.bodyS.copyWith(color: c.textMuted),
                      ),
                    const SizedBox(height: MdSpace.s1),
                    Text(
                      student.name,
                      style: MdType.bodyStrong.copyWith(color: c.goldText),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

String scheduleLine(ScheduleSlot s) {
  final parts = [
    weekdayName(s.day),
    s.time,
    '${s.durationMinutes} $homeMinutes',
    if (s.location != null && s.location!.isNotEmpty) s.location!,
  ];
  return parts.join(' · ');
}

class GroupCard extends StatelessWidget {
  const GroupCard(this.student, {super.key});
  final FamilyStudent student;

  @override
  Widget build(BuildContext context) {
    final g = student.group;
    final slots = g?.schedule ?? student.privateSchedule ?? const [];
    if (g == null && slots.isEmpty) return const SizedBox.shrink();
    final c = MdColors.of(context);
    return MdCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            g == null ? homeScheduleTitle : homeGroupTitle,
            style: MdType.caption.copyWith(color: c.textMuted),
          ),
          if (g != null) ...[
            const SizedBox(height: MdSpace.s1),
            Text(g.name, style: MdType.titleM.copyWith(color: c.text)),
            if (g.subject != null && g.subject!.isNotEmpty)
              Text(
                g.subject!,
                style: MdType.bodyS.copyWith(color: c.textMuted),
              ),
          ],
          if (slots.isNotEmpty) ...[
            const SizedBox(height: MdSpace.s2),
            for (final s in slots)
              Padding(
                padding: const EdgeInsetsDirectional.only(top: MdSpace.s1),
                child: Text(scheduleLine(s), style: MdType.body),
              ),
          ],
        ],
      ),
    );
  }
}

String attendanceLabel(FamilyAttendanceStatus s, String raw) => switch (s) {
  FamilyAttendanceStatus.present => attendancePresent,
  FamilyAttendanceStatus.late => attendanceLate,
  FamilyAttendanceStatus.absent => attendanceAbsent,
  FamilyAttendanceStatus.unknown => raw,
};

String homeworkLabel(FamilyHomeworkStatus s, String raw) => switch (s) {
  FamilyHomeworkStatus.done => homeworkDone,
  FamilyHomeworkStatus.notDone => homeworkNotDone,
  FamilyHomeworkStatus.late => homeworkLate,
  FamilyHomeworkStatus.notSubmitted => homeworkNotSubmitted,
  FamilyHomeworkStatus.unknown => raw,
};

MdPillTone homeworkTone(FamilyHomeworkStatus s) => switch (s) {
  FamilyHomeworkStatus.done => MdPillTone.ok,
  FamilyHomeworkStatus.late => MdPillTone.gold,
  FamilyHomeworkStatus.notDone ||
  FamilyHomeworkStatus.notSubmitted => MdPillTone.warn,
  FamilyHomeworkStatus.unknown => MdPillTone.neutral,
};

class _Count extends StatelessWidget {
  const _Count({super.key, required this.label, required this.value});
  final String label;
  final int value;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return Expanded(
      child: Column(
        children: [
          Text('$value', style: MdType.titleM.copyWith(color: c.text)),
          Text(label, style: MdType.caption.copyWith(color: c.textMuted)),
        ],
      ),
    );
  }
}

class _LastDay extends StatelessWidget {
  const _LastDay({
    super.key,
    required this.date,
    required this.label,
    required this.tone,
  });
  final String date;
  final String label;
  final MdPillTone tone;

  @override
  Widget build(BuildContext context) => MdPill(
    label: '${weekdayOf(date)} ${dayMonth(date)} · $label',
    tone: tone,
  );
}

class AttendanceCard extends StatelessWidget {
  const AttendanceCard(this.summary, {super.key});
  final AttendanceSummary summary;

  @override
  Widget build(BuildContext context) {
    int n(FamilyAttendanceStatus s) => summary.counts[s] ?? 0;
    return _SummaryCard(
      title: homeAttendance,
      counts: [
        _Count(
          key: const Key('attendance-present'),
          label: attendancePresent,
          value: n(FamilyAttendanceStatus.present),
        ),
        _Count(
          key: const Key('attendance-late'),
          label: attendanceLate,
          value: n(FamilyAttendanceStatus.late),
        ),
        _Count(
          key: const Key('attendance-absent'),
          label: attendanceAbsent,
          value: n(FamilyAttendanceStatus.absent),
        ),
      ],
      days: [
        for (final d in summary.lastDays)
          _LastDay(
            key: Key('last-day-attendance-${d.date}'),
            date: d.date,
            label: attendanceLabel(d.status, d.statusRaw),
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
    return _SummaryCard(
      title: homeHomework,
      counts: [
        _Count(
          key: const Key('homework-done'),
          label: homeworkDone,
          value: n(FamilyHomeworkStatus.done),
        ),
        _Count(
          key: const Key('homework-late'),
          label: homeworkLate,
          value: n(FamilyHomeworkStatus.late),
        ),
        _Count(
          key: const Key('homework-not_done'),
          label: homeworkNotDone,
          value: n(FamilyHomeworkStatus.notDone),
        ),
        _Count(
          key: const Key('homework-not_submitted'),
          label: homeworkNotSubmitted,
          value: n(FamilyHomeworkStatus.notSubmitted),
        ),
      ],
      days: [
        for (final d in summary.lastDays)
          _LastDay(
            key: Key('last-day-homework-${d.date}'),
            date: d.date,
            label: homeworkLabel(d.status, d.statusRaw),
            tone: homeworkTone(d.status),
          ),
      ],
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.title,
    required this.counts,
    required this.days,
  });
  final String title;
  final List<Widget> counts;
  final List<Widget> days;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return MdCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: MdType.bodyStrong.copyWith(color: c.text)),
          const SizedBox(height: MdSpace.s3),
          Row(children: counts),
          if (days.isNotEmpty) ...[
            const SizedBox(height: MdSpace.s3),
            Text(
              homeLastDays,
              style: MdType.caption.copyWith(color: c.textMuted),
            ),
            const SizedBox(height: MdSpace.s1),
            Wrap(spacing: MdSpace.s2, runSpacing: MdSpace.s1, children: days),
          ],
        ],
      ),
    );
  }
}

class LatestExamCard extends StatelessWidget {
  const LatestExamCard(this.exam, {super.key});
  final ExamSummary? exam;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final e = exam;
    return MdCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            homeLatestExam,
            style: MdType.caption.copyWith(color: c.textMuted),
          ),
          const SizedBox(height: MdSpace.s1),
          if (e == null)
            Text(homeNoExam, style: MdType.body.copyWith(color: c.textMuted))
          else ...[
            Text(e.title, style: MdType.titleM.copyWith(color: c.text)),
            const SizedBox(height: MdSpace.s1),
            Row(
              children: [
                if (e.score != null && e.totalMarks != null)
                  MarksText(
                    e.score!,
                    e.totalMarks!,
                    style: MdType.bodyStrong.copyWith(color: c.text),
                  )
                else
                  Text(e.statusRaw, style: MdType.body),
                if (e.percent != null) ...[
                  const SizedBox(width: MdSpace.s2),
                  MdPill(
                    label: '${_percent(e.percent!)}%',
                    tone: MdPillTone.gold,
                  ),
                ],
                const Spacer(),
                if (e.examDate != null)
                  Text(
                    fullDate(e.examDate!),
                    style: MdType.caption.copyWith(color: c.textMuted),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

String _percent(num p) => p == p.roundToDouble() ? '${p.round()}' : '$p';
