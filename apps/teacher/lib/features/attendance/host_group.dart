import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../core/day_label.dart';
import '../../core/pick_sheets.dart';
import '../../core/tenant_clock.dart';
import '../../core/time_label.dart';
import '../../data/repos/classes_repository.dart';
import '../../data/repos/students_repository.dart';
import '../classes/class_words.dart';

/// How early somebody comes to a class, and how long after it a card is still shown for it.
const _early = 90;
const _after = 15;

/// Whose class a student came to at [now]: his own group's, or another's in place of the one he missed or will miss.
///
/// - [host] is the other group, and null for his own. It is another only when the timetable says so: his has no class now, and one
///   of the same year and subject has. Whatever it does not know is his own, because a class he is not in marks him missing in
///   his, and his family is told he did not come.
/// - [own] is his group when its timetable has no class now, whether or not another was found: worth asking about.
({GroupRow? host, GroupRow? own}) hostOf(
  StudentRow s, {
  required Iterable<GroupRow> groups,
  required Iterable<ClassDayEntry> changes,
  required ({String date, int minute}) now,
  String? openedFrom,
}) {
  const none = (host: null, own: null);
  final own = groups.where((g) => g.id == s.groupId).firstOrNull;
  if (own == null || own.schedule.isEmpty || own.id == openedFrom) return none;
  List<HeldClass> on(GroupRow g) => [
    for (final h in _heldBy(g, changes, now.date))
      if (h.startMinute - _early <= now.minute &&
          now.minute <= h.endMinute + _after)
        h,
  ];
  if (on(own).isNotEmpty) return none;
  GroupRow? best;
  int? gap;
  for (final g in groups) {
    if (g.id == own.id || !sameClassFor(own, g)) continue;
    for (final h in on(g)) {
      // The roll call the scanner was opened from is the class the teacher is standing in.
      final d = g.id == openedFrom ? -1 : (h.startMinute - now.minute).abs();
      if (gap == null || d < gap) {
        gap = d;
        best = g;
      }
    }
  }
  return (host: best, own: own);
}

/// Whether a student of [own] learns the same thing in [other].
bool sameClassFor(GroupRow own, GroupRow other) =>
    other.status == GroupStatus.active &&
    other.gradeYear == own.gradeYear &&
    other.subject.trim() == own.subject.trim();

/// Of one student's marks, the ones that have to do with another group than his ([own]), each with what to say about it:
/// `مع الأحد 5 م`, and under a class he missed, the one that made it up in the same week: `عوّضها الأحد مع الأحد 5 م`.
Map<String, String> besideHisGroup(
  Iterable<AttendanceRow> marks, {
  required String? own,
  required Map<String, GroupRow> groups,
}) {
  String name(String id) => groups[id]?.name ?? 'مجموعة تانية';
  final out = <String, String>{};
  final byDay = [...marks]..sort((a, b) => a.date.compareTo(b.date));
  final free = <AttendanceRow>[];
  for (final m in byDay) {
    if (m.groupId == own) continue;
    out[m.id] = 'مع ${name(m.groupId)}';
    if (m.status != AttendanceStatus.absent) free.add(m);
  }
  for (final m in byDay) {
    if (m.groupId != own || m.status != AttendanceStatus.absent) continue;
    final last = addDays(m.date, 6);
    final made = free
        .where(
          (x) => x.date.compareTo(m.date) >= 0 && x.date.compareTo(last) <= 0,
        )
        .firstOrNull;
    if (made == null) continue;
    free.remove(made);
    out[m.id] = 'عوّضها ${weekdayAr(made.date)} مع ${name(made.groupId)}';
  }
  return out;
}

List<HeldClass> _heldBy(
  GroupRow g,
  Iterable<ClassDayEntry> changes,
  String date,
) => classesOn(
  date,
  weekOf(g),
  changesOf(changes.where((e) => e.row.groupId == g.id)),
);

/// Asks whose class he came to: his own group first, then the ones he could have come to instead, today's before the rest.
Future<GroupRow?> pickHost(
  BuildContext context, {
  required StudentRow student,
  required GroupRow own,
  required Iterable<GroupRow> groups,
  required Iterable<ClassDayEntry> changes,
  required String date,
  required String current,
}) {
  final others =
      [
        for (final g in groups)
          if (g.id != own.id && sameClassFor(own, g))
            (group: g, held: _heldBy(g, changes, date).firstOrNull),
      ]..sort((a, b) {
        final x = a.held?.time, y = b.held?.time;
        if (x == null || y == null) return x == y ? 0 : (x == null ? 1 : -1);
        return x.compareTo(y);
      });
  return showBandSheet<GroupRow>(context, (context) {
    final c = MdColors.of(context);
    Widget row(GroupRow g, String sub) => MdListRow(
      key: Key('host:${g.id}'),
      title: g.name,
      subtitle: sub,
      leading: MdAvatar(
        name: g.name,
        size: 40,
        color: groupAccent(g.color, g.id).color,
      ),
      trailing: g.id == current
          ? Icon(Icons.check_rounded, color: c.ok)
          : const Icon(Icons.chevron_right_rounded),
      onTap: () => Navigator.pop(context, g),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BandSheetHead(
          title: 'حضر مع أنهي مجموعة؟',
          section: MdSection.attendance,
          value: Builder(
            builder: (context) => Text(
              student.name,
              style: MdType.body.copyWith(color: MdColors.of(context).text),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.all(MdSpace.s4),
          child: MdListGroup(
            children: [
              row(own, 'مجموعته'),
              for (final (:group, :held) in others)
                row(
                  group,
                  held == null
                      ? 'مالهاش حصة النهارده'
                      : 'حصتها النهارده ${timeLabelAr(held.time)}',
                ),
            ],
          ),
        ),
      ],
    );
  });
}

/// Finds a student of another group by name, phone or code, to mark him with this one. [groups] are all of them, by id.
Future<StudentRow?> pickGuest(
  BuildContext context, {
  required StudentsAccess students,
  required GroupRow group,
  required Map<String, GroupRow> groups,
  Set<String> except = const {},
  String query = '',
}) async {
  final all = [
    for (final e in await students.watch(status: StudentStatus.active).first)
      if (e.student.groupId != group.id && !except.contains(e.student.id))
        e.student,
  ];
  if (!context.mounted) return null;
  return showBandSheet<StudentRow>(
    context,
    (_) => _GuestSheet(all: all, group: group, groups: groups, query: query),
  );
}

class _GuestSheet extends StatefulWidget {
  const _GuestSheet({
    required this.all,
    required this.group,
    required this.groups,
    required this.query,
  });

  final List<StudentRow> all;
  final GroupRow group;
  final Map<String, GroupRow> groups;
  final String query;

  @override
  State<_GuestSheet> createState() => _GuestSheetState();
}

class _GuestSheetState extends State<_GuestSheet> {
  static const _most = 8;

  late final _typed = TextEditingController(text: widget.query);

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  /// Who learns the same thing first: the others hardly come to this class.
  List<StudentRow> get _found {
    final q = _typed.text.trim();
    if (q.length < 2) return const [];
    final found = widget.all.where((s) => studentMatches(s, q)).toList();
    bool same(StudentRow s) {
      final own = widget.groups[s.groupId];
      return own != null && sameClassFor(own, widget.group);
    }

    return [
      ...found.where(same),
      ...found.where((s) => !same(s)),
    ].take(_most).toList();
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final found = _found;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const BandSheetHead(
          title: 'مين جه مع المجموعة؟',
          section: MdSection.attendance,
        ),
        Padding(
          padding: const EdgeInsetsDirectional.all(MdSpace.s4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: MdSpace.s3,
            children: [
              MdSearchField(
                key: const Key('guestSearch'),
                hint: 'الاسم أو الموبايل أو الكود',
                controller: _typed,
                autofocus: widget.query.isEmpty,
                onChanged: (_) => setState(() {}),
              ),
              if (found.isEmpty)
                Text(
                  _typed.text.trim().length < 2
                      ? 'طالب من مجموعة تانية جه يعوّض حصته؟ هيتسجّل حاضر هنا، وأهله هيعرفوا إنه وصل.'
                      : 'مفيش طالب بالاسم ده في المجموعات التانية.',
                  style: MdType.body.copyWith(color: c.textMuted),
                )
              else
                MdListGroup(
                  children: [
                    for (final s in found)
                      MdListRow(
                        key: Key('guest:${s.id}'),
                        title: s.name,
                        subtitle: s.groupId == null
                            ? 'من غير مجموعة'
                            : 'من ${widget.groups[s.groupId]?.name ?? 'مجموعة تانية'}',
                        leading: MdAvatar(
                          name: s.name,
                          size: 40,
                          color: MdSection.attendance.color,
                        ),
                        trailing: Icon(Icons.add_rounded, color: c.ok),
                        onTap: () => Navigator.pop(context, s),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }
}
