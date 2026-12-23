import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/permission_gate.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/students_repository.dart';
import 'tabs/profile_tab.dart' show statusLabel;

/// The Students tab: search, group and status filters. Needs `view_students`;
/// adding needs `edit_students` (fails closed).
class StudentsListPage extends StatefulWidget {
  const StudentsListPage({super.key, required this.students, this.groups});

  final StudentsAccess students;
  final GroupsAccess? groups;

  @override
  State<StudentsListPage> createState() => _StudentsListPageState();
}

class _StudentsListPageState extends State<StudentsListPage> {
  String _query = '';
  String? _groupId;
  StudentStatus? _status;
  late Stream<List<StudentEntry>> _stream = _open();
  late final _groups = widget.groups?.watchAll();

  Stream<List<StudentEntry>> _open() =>
      widget.students.watch(groupId: _groupId, query: _query, status: _status);

  void _refilter(VoidCallback change) => setState(() {
    change();
    _stream = _open();
  });

  @override
  Widget build(BuildContext context) {
    if (!context.can(kViewStudents)) {
      return const Center(
        child: MdEmptyState(
          title: 'غير متاح',
          body: 'ليس لديك صلاحية عرض الطلاب.',
        ),
      );
    }
    final canEdit = context.can(kEditStudents);
    return StreamBuilder<List<GroupEntry>>(
      stream: _groups,
      builder: (context, snap) =>
          _page(context, canEdit, snap.data ?? const <GroupEntry>[]),
    );
  }

  Widget _page(BuildContext context, bool canEdit, List<GroupEntry> groups) {
    final hue = {
      for (final g in groups)
        g.group.id: groupAccent(g.group.color, g.group.id).color,
    };
    final groupName = {for (final g in groups) g.group.id: g.group.name};
    final c = MdColors.of(context);
    return Stack(
      children: [
        Column(
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 8, 0),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('search'),
                      style: MdType.body.copyWith(color: c.text),
                      decoration: InputDecoration(
                        hintText: 'ابحث بالاسم أو الموبايل أو الكود',
                        prefixIcon: Icon(
                          Icons.search_rounded,
                          color: c.textMuted,
                        ),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: 13,
                        ),
                      ),
                      onChanged: (v) => _refilter(() => _query = v),
                    ),
                  ),
                  IconButton(
                    key: const Key('printCards'),
                    tooltip: 'طباعة بطاقات الطلاب',
                    onPressed: () => context.push('/students/print-cards'),
                    icon: Icon(Icons.print_outlined, color: c.textMuted),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            MdChipBar(
              children: [
                for (final g in groups)
                  MdChip(
                    key: Key('filterGroup:${g.group.id}'),
                    label: g.group.name,
                    color: hue[g.group.id],
                    selected: _groupId == g.group.id,
                    onTap: () => _refilter(
                      () =>
                          _groupId = _groupId == g.group.id ? null : g.group.id,
                    ),
                  ),
                for (final s in const [
                  StudentStatus.active,
                  StudentStatus.inactive,
                  StudentStatus.suspended,
                ])
                  MdChip(
                    key: Key('filterStatus:${s.wire}'),
                    label: statusLabel(s),
                    selected: _status == s,
                    onTap: () =>
                        _refilter(() => _status = _status == s ? null : s),
                  ),
              ],
            ),
            Expanded(
              child: StreamBuilder<List<StudentEntry>>(
                stream: _stream,
                builder: (context, snap) {
                  if (snap.hasError) {
                    return const Center(
                      child: MdEmptyState(
                        title: 'تعذّر تحميل الطلاب',
                        body: 'حاول مرة أخرى بعد قليل.',
                      ),
                    );
                  }
                  final list = snap.data;
                  if (list == null) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (list.isEmpty) {
                    final filtering =
                        _query.isNotEmpty ||
                        _groupId != null ||
                        _status != null;
                    return Center(
                      child: MdEmptyState(
                        icon: Icons.people_outline_rounded,
                        title: filtering
                            ? 'لا يوجد طلاب مطابقون'
                            : 'لا يوجد طلاب بعد',
                        body: !filtering && canEdit
                            ? 'أضف أول طالب لتبدأ.'
                            : null,
                        action: !filtering && canEdit
                            ? MdButton(
                                label: 'طالب جديد',
                                onPressed: () => context.push('/students/new'),
                              )
                            : null,
                      ),
                    );
                  }
                  return ListView.builder(
                    padding: const EdgeInsetsDirectional.fromSTEB(
                      MdSpace.s4,
                      MdSpace.s3,
                      MdSpace.s4,
                      MdSpace.s16 * 2,
                    ),
                    itemCount: list.length,
                    itemBuilder: (context, i) {
                      final e = list[i];
                      final s = e.student;
                      final pills = [
                        if (s.status != StudentStatus.active)
                          MdPill(
                            label: statusLabel(s.status),
                            tone: MdPillTone.warn,
                          ),
                        if (s.isOverLimit)
                          MdPill(
                            key: Key('overLimit:${s.id}'),
                            label: 'أُنشئ بعد تجاوز الحد',
                            tone: MdPillTone.warn,
                          ),
                        if (e.pending)
                          const MdPill(
                            label: 'قيد المزامنة',
                            tone: MdPillTone.caution,
                          ),
                      ];
                      return MdListGroup.item(
                        index: i,
                        count: list.length,
                        child: MdListRow(
                          key: Key('student:${s.id}'),
                          title: s.name,
                          subtitle:
                              groupName[s.groupId] ?? s.phone ?? s.parentPhone,
                          leading: MdAvatar(
                            name: s.name,
                            color: hue[s.groupId] ?? MdAccent.slate.color,
                          ),
                          trailing: pills.isEmpty
                              ? null
                              : Wrap(spacing: MdSpace.s1, children: pills),
                          onTap: () => context.push('/students/${s.id}'),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
        if (canEdit)
          PositionedDirectional(
            end: MdSpace.s4,
            bottom: MdSpace.s4,
            child: FloatingActionButton.extended(
              key: const Key('addStudent'),
              onPressed: () => context.push('/students/new'),
              icon: const Icon(Icons.add),
              label: const Text('طالب جديد'),
            ),
          ),
      ],
    );
  }
}
