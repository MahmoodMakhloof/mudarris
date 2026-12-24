import 'package:flutter/material.dart';
import 'package:mudarris_design/mudarris_design.dart';

/// Hidden from the app, or forgotten as well.
enum StudentRemoval { delete, erase }

/// Asks before a student goes. The owner ([mayErase]) may also have him forgotten: a parent who asks for his child's data to be
/// erased has a right to it. Null: nothing was chosen.
Future<StudentRemoval?> showDeleteStudent(
  BuildContext context, {
  required String name,
  required bool mayErase,
}) => showDialog<StudentRemoval>(
  context: context,
  barrierColor: MdColors.of(context).scrim,
  builder: (_) => Dialog(
    backgroundColor: Colors.transparent,
    elevation: 0,
    insetPadding: const EdgeInsets.all(MdSpace.s6),
    child: _DeleteStudent(name: name, mayErase: mayErase),
  ),
);

class _DeleteStudent extends StatefulWidget {
  const _DeleteStudent({required this.name, required this.mayErase});

  final String name;
  final bool mayErase;

  @override
  State<_DeleteStudent> createState() => _DeleteStudentState();
}

class _DeleteStudentState extends State<_DeleteStudent> {
  bool _erase = false;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context).paper;
    return SingleChildScrollView(
      child: MdDialog(
        title: 'تحذف ${widget.name}؟',
        body: 'هيختفي من مجموعته ومن التطبيق، وأكواد عيلته هتقف.',
        content: widget.mayErase
            ? CheckboxListTile(
                key: const Key('eraseToo'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _erase,
                onChanged: (v) => setState(() => _erase = v ?? false),
                title: Text(
                  'امسح بياناته نهائيًا',
                  style: MdType.body.copyWith(color: c.text),
                ),
                subtitle: Text(
                  'اسمه وأرقامه وحضوره ودرجاته، ومفيش رجوع. فواتيره بتفضل من غير اسم، عشان حساباتك.',
                  style: MdType.bodyS.copyWith(color: c.textMuted),
                ),
              )
            : null,
        actions: [
          MdButton(
            label: 'إلغاء',
            kind: MdButtonKind.ghost,
            onPressed: () => Navigator.of(context).pop(),
          ),
          MdButton(
            key: const Key('confirmDelete'),
            label: _erase ? 'احذف وامسح' : 'حذف',
            kind: MdButtonKind.danger,
            onPressed: () => Navigator.of(
              context,
            ).pop(_erase ? StudentRemoval.erase : StudentRemoval.delete),
          ),
        ],
      ),
    );
  }
}
