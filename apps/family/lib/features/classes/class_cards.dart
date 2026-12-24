import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../core/dates.dart';
import '../../core/labels.dart';
import '../shell/shell_links.dart';
import 'class_words.dart';

/// What the home says about classes: when the next one is, the near ones that were cancelled, moved or added, and what the
/// teacher wrote about the last one.
class HomeClasses {
  const HomeClasses._({
    required this.from,
    required this.next,
    required this.changes,
    required this.last,
  });

  /// [today] is the server's `YYYY-MM-DD`; [now] is [phoneClock] when null.
  factory HomeClasses.of({
    required FamilyStudent student,
    required List<ClassChange> changes,
    required ClassNote? last,
    required String today,
    DateTime? now,
  }) {
    final at = now ?? phoneClock();
    final from = dayToCountFrom(today, at);
    final next = nextClassOf(student, changes, today: today, now: at);
    final limit = ymd(
      DateTime.parse('${from}T00:00:00Z').add(const Duration(days: 14)),
    );
    return HomeClasses._(
      from: from,
      next: next,
      last: last,
      changes: [
        for (final c in changes)
          // The next class says itself what was changed in it.
          if (c != next?.change &&
              (c.heldOn ?? c.date).compareTo(from) >= 0 &&
              c.date.compareTo(limit) <= 0)
            c,
      ]..sort((a, b) => a.date.compareTo(b.date)),
    );
  }

  /// The day it is counted from.
  final String from;
  final HeldClass? next;
  final List<ClassChange> changes;
  final ClassNote? last;

  bool get isEmpty =>
      next == null &&
      changes.isEmpty &&
      last?.homework == null &&
      last?.topic == null;
}

/// On the home, what a family asks every day: is there a class, when, and what is the homework.
class ClassesCard extends StatelessWidget {
  const ClassesCard(this.classes, {super.key});

  final HomeClasses classes;

  @override
  Widget build(BuildContext context) {
    final HomeClasses(:from, :next, :last) = classes;
    final links = ShellLinks.of(context);
    Widget changed(ClassChange c) => MdListRow(
      key: Key('change-${c.date}'),
      leading: MdIconTile(
        c.plan == ClassPlan.extra
            ? Icons.event_available_outlined
            : Icons.event_busy_outlined,
        section: MdSection.money,
        size: 42,
      ),
      title: changeSentence(c),
      subtitle: c.note,
      subtitleLines: 4,
    );
    // By their days, the next class in its place among them.
    bool sooner(ClassChange c) =>
        next == null || c.date.compareTo(next.date) < 0;
    return MdListGroup(
      children: [
        for (final c in classes.changes)
          if (sooner(c)) changed(c),
        if (next != null)
          MdListRow(
            key: const Key('next-class'),
            leading: const MdIconTile(
              Icons.schedule_rounded,
              section: MdSection.attendance,
              size: 42,
            ),
            title: '$classNext: ${nearDay(next.date, from)}',
            subtitle: [
              [
                time12(next.time),
                '${next.durationMinutes} $homeMinutes',
                if ((next.location ?? '').isNotEmpty) next.location!,
              ].join('، '),
              _why(next.change),
              next.change?.note,
            ].nonNulls.join('\n'),
            subtitleLines: 6,
          ),
        for (final c in classes.changes)
          if (!sooner(c)) changed(c),
        if (last?.homework != null || last?.topic != null)
          _Written(last!, onTap: links?.openClasses),
        if (links != null)
          MdListRow(
            key: const Key('all-classes'),
            title: classesAll,
            trailing: Icon(
              Icons.chevron_right_rounded,
              color: MdColors.of(context).textMuted,
              size: 22,
            ),
            onTap: links.openClasses,
          ),
      ],
    );
  }
}

/// Why the next class is not in the timetable: `بدل حصة السبت 12 ديسمبر`, `حصة زيادة`.
String? _why(ClassChange? c) => switch (c?.plan) {
  ClassPlan.extra => classExtra,
  ClassPlan.moved when c!.date != c.newDate =>
    '$classInsteadOf ${weekdayOf(c.date)} ${dayMonth(c.date)}',
  _ => null,
};

/// The homework in full, and what was taught.
class _Written extends StatelessWidget {
  const _Written(this.note, {this.onTap});

  final ClassNote note;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    key: const Key('last-class'),
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsetsDirectional.symmetric(
        horizontal: 16,
        vertical: 12,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const MdIconTile(
            Icons.menu_book_outlined,
            section: MdSection.homework,
            size: 42,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: ClassWords(
              note,
              from: '$classFrom ${weekdayOf(note.date)} ${dayMonth(note.date)}',
            ),
          ),
        ],
      ),
    ),
  );
}

/// What a teacher wrote about one class: the homework first, it is what is waited for.
class ClassWords extends StatelessWidget {
  const ClassWords(this.note, {super.key, this.from});

  final ClassNote note;

  /// Which class it is of, when nothing around says it.
  final String? from;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final muted = MdType.bodyS.copyWith(color: c.textMuted);
    final homework = note.homework, topic = note.topic;
    Widget part(String label, String words) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: muted),
        MdReadText(words, style: MdType.bodyL.copyWith(color: c.text)),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (homework != null)
          part(from == null ? classHomework : '$classHomework $from', homework),
        if (homework != null && topic != null) const SizedBox(height: 8),
        if (topic != null)
          part(
            from == null || homework != null ? classTopic : '$classTopic $from',
            topic,
          ),
      ],
    );
  }
}
