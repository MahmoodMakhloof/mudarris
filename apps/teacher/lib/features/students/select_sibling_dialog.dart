import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../data/repos/students_repository.dart';

/// Picks the student to link as [exclude]'s sibling. Pops with the picked id
/// through its own context (the dialog lives on the root navigator).
class SelectSiblingDialog extends StatefulWidget {
  const SelectSiblingDialog({
    super.key,
    required this.students,
    required this.exclude,
  });

  final StudentsAccess students;
  final StudentRow exclude;

  @override
  State<SelectSiblingDialog> createState() => _SelectSiblingDialogState();
}

class _SelectSiblingDialogState extends State<SelectSiblingDialog> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return Dialog(
      backgroundColor: Colors.transparent,
      child: Material(
        color: c.surfaceRaised,
        borderRadius: BorderRadius.circular(MdRadius.lg),
        child: Padding(
          padding: const EdgeInsetsDirectional.all(MdSpace.s4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'اختر الأخ أو الأخت',
                style: MdType.titleM.copyWith(color: c.text),
              ),
              const SizedBox(height: MdSpace.s3),
              MdTextField(
                key: const Key('siblingSearch'),
                label: 'ابحث بالاسم',
                onChanged: (v) => setState(() => _query = v),
              ),
              const SizedBox(height: MdSpace.s2),
              Flexible(
                child: SizedBox(
                  height: 280,
                  child: StreamBuilder<List<StudentEntry>>(
                    stream: widget.students.watch(query: _query),
                    builder: (context, snap) {
                      final list = [
                        for (final e in snap.data ?? const <StudentEntry>[])
                          if (e.student.id != widget.exclude.id &&
                              (widget.exclude.familyId == null ||
                                  e.student.familyId !=
                                      widget.exclude.familyId))
                            e,
                      ];
                      if (snap.data == null) {
                        return const Center(
                          child: CircularProgressIndicator(),
                        );
                      }
                      if (list.isEmpty) {
                        return Center(
                          child: Text(
                            'لا يوجد طلاب مطابقون.',
                            style: MdType.bodyS.copyWith(color: c.textMuted),
                          ),
                        );
                      }
                      return ListView(
                        children: [
                          for (final e in list)
                            Padding(
                              padding: const EdgeInsetsDirectional.only(
                                bottom: MdSpace.s2,
                              ),
                              child: MdListRow(
                                key: Key('sibling:${e.student.id}'),
                                title: e.student.name,
                                onTap: () => Navigator.of(
                                  context,
                                ).pop(e.student.id),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: MdSpace.s2),
              MdButton(
                label: 'إلغاء',
                kind: MdButtonKind.ghost,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
