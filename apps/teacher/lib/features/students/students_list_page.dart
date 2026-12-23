import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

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
    return Stack(
      children: [
        Column(
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(
                MdSpace.s4,
                MdSpace.s4,
                MdSpace.s4,
                MdSpace.s2,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: MdTextField(
                      key: const Key('search'),
                      label: 'بحث بالاسم أو الموبايل أو كود البطاقة',
                      onChanged: (v) => _refilter(() => _query = v),
                    ),
                  ),
                  IconButton(
                    key: const Key('printCards'),
                    tooltip: 'طباعة بطاقات الطلاب',
                    onPressed: () => context.push('/students/print-cards'),
                    icon: const Icon(Icons.print_outlined),
                  ),
                ],
              ),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsetsDirectional.symmetric(
                horizontal: MdSpace.s4,
              ),
              child: Row(
                children: [
                  for (final s in const [
                    StudentStatus.active,
                    StudentStatus.inactive,
                    StudentStatus.suspended,
                  ])
                    Padding(
                      padding: const EdgeInsetsDirectional.only(
                        end: MdSpace.s2,
                      ),
                      child: FilterChip(
                        key: Key('filterStatus:${s.wire}'),
                        label: Text(statusLabel(s)),
                        selected: _status == s,
                        onSelected: (on) =>
                            _refilter(() => _status = on ? s : null),
                      ),
                    ),
                ],
              ),
            ),
            if (widget.groups != null)
              StreamBuilder<List<GroupEntry>>(
                stream: widget.groups!.watchAll(),
                builder: (context, snap) {
                  final groups = snap.data ?? const <GroupEntry>[];
                  if (groups.isEmpty) return const SizedBox.shrink();
                  return SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsetsDirectional.symmetric(
                      horizontal: MdSpace.s4,
                    ),
                    child: Row(
                      children: [
                        for (final g in groups)
                          Padding(
                            padding: const EdgeInsetsDirectional.only(
                              end: MdSpace.s2,
                            ),
                            child: FilterChip(
                              key: Key('filterGroup:${g.group.id}'),
                              label: Text(g.group.name),
                              selected: _groupId == g.group.id,
                              onSelected: (on) => _refilter(
                                () => _groupId = on ? g.group.id : null,
                              ),
                            ),
                          ),
                      ],
                    ),
                  );
                },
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
                  return ListView(
                    padding: const EdgeInsetsDirectional.fromSTEB(
                      MdSpace.s4,
                      MdSpace.s3,
                      MdSpace.s4,
                      MdSpace.s16 * 2,
                    ),
                    children: [
                      for (final e in list)
                        Padding(
                          padding: const EdgeInsetsDirectional.only(
                            bottom: MdSpace.s2,
                          ),
                          child: MdListRow(
                            key: Key('student:${e.student.id}'),
                            title: e.student.name,
                            subtitle: e.student.phone ?? e.student.parentPhone,
                            trailing: Wrap(
                              spacing: MdSpace.s1,
                              children: [
                                if (e.student.status != StudentStatus.active)
                                  MdPill(
                                    label: statusLabel(e.student.status),
                                    tone: MdPillTone.warn,
                                  ),
                                if (e.student.isOverLimit)
                                  MdPill(
                                    key: Key('overLimit:${e.student.id}'),
                                    label: 'أُنشئ بعد تجاوز الحد',
                                    tone: MdPillTone.warn,
                                  ),
                                if (e.pending)
                                  const MdPill(
                                    label: 'قيد المزامنة',
                                    tone: MdPillTone.caution,
                                  ),
                              ],
                            ),
                            onTap: () =>
                                context.push('/students/${e.student.id}'),
                          ),
                        ),
                    ],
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
