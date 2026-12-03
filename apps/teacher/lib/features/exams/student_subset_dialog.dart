import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

/// Picks a subset of [students] (an exam's participants, smart students, bonus or
/// show-wrong lists). With [withHardCount] every picked student also gets an
/// optional count of hard questions (blank = the default, a fifth of the questions).
///
/// Returns the picked student ids in the order they were picked, each with its
/// hard count (null when blank), or null when cancelled. The dialog closes with its
/// own builder context on the root navigator.
Future<Map<String, int?>?> showStudentSubsetDialog(
  BuildContext context, {
  required String title,
  required List<StudentRow> students,
  required Map<String, int?> initial,
  bool withHardCount = false,
}) => showDialog<Map<String, int?>>(
  context: context,
  barrierColor: MdColors.of(context).scrim,
  builder: (dialogContext) => _SubsetDialog(
    title: title,
    students: students,
    initial: initial,
    withHardCount: withHardCount,
    close: (r) => Navigator.of(dialogContext).pop(r),
  ),
);

class _SubsetDialog extends StatefulWidget {
  const _SubsetDialog({
    required this.title,
    required this.students,
    required this.initial,
    required this.withHardCount,
    required this.close,
  });

  final String title;
  final List<StudentRow> students;
  final Map<String, int?> initial;
  final bool withHardCount;
  final void Function(Map<String, int?>? result) close;

  @override
  State<_SubsetDialog> createState() => _SubsetDialogState();
}

class _SubsetDialogState extends State<_SubsetDialog> {
  late final Map<String, int?> _picked = {...widget.initial};
  final _hard = <String, TextEditingController>{};
  String? _error;

  TextEditingController _controller(String id) => _hard.putIfAbsent(
    id,
    () => TextEditingController(text: _picked[id]?.toString() ?? ''),
  );

  @override
  void dispose() {
    for (final c in _hard.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _done() {
    final out = <String, int?>{};
    for (final id in _picked.keys) {
      int? hard;
      if (widget.withHardCount) {
        final t = normalizeDigits(_controller(id).text.trim());
        if (t.isNotEmpty) {
          hard = int.tryParse(t);
          if (hard == null || hard < 0 || hard > 300) {
            setState(() => _error = 'عدد الأسئلة الصعبة من 0 إلى 300');
            return;
          }
        }
      }
      out[id] = hard;
    }
    widget.close(out);
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final students = widget.students;
    return Dialog(
      backgroundColor: c.surfaceRaised,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 560, maxWidth: 480),
        child: Padding(
          padding: const EdgeInsetsDirectional.all(MdSpace.s4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(widget.title, style: MdType.titleM.copyWith(color: c.text)),
              const SizedBox(height: MdSpace.s2),
              Text(
                '${_picked.length} من ${students.length}',
                style: MdType.bodyS.copyWith(color: c.textMuted),
              ),
              Row(
                children: [
                  TextButton(
                    key: const Key('subsetAll'),
                    onPressed: () => setState(() {
                      for (final s in students) {
                        _picked.putIfAbsent(s.id, () => null);
                      }
                    }),
                    child: const Text('تحديد الكل'),
                  ),
                  TextButton(
                    key: const Key('subsetNone'),
                    onPressed: () => setState(_picked.clear),
                    child: const Text('إلغاء التحديد'),
                  ),
                ],
              ),
              Flexible(
                child: students.isEmpty
                    ? const Padding(
                        padding: EdgeInsetsDirectional.all(MdSpace.s4),
                        child: Text('لا يوجد طلاب في هذه المجموعة.'),
                      )
                    : ListView(
                        shrinkWrap: true,
                        children: [
                          for (final s in students)
                            Column(
                              children: [
                                CheckboxListTile(
                                  key: Key('pick:${s.id}'),
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(s.name),
                                  value: _picked.containsKey(s.id),
                                  onChanged: (v) => setState(() {
                                    if (v ?? false) {
                                      _picked[s.id] = null;
                                    } else {
                                      _picked.remove(s.id);
                                    }
                                  }),
                                ),
                                if (widget.withHardCount &&
                                    _picked.containsKey(s.id))
                                  Padding(
                                    padding: const EdgeInsetsDirectional.only(
                                      bottom: MdSpace.s2,
                                    ),
                                    child: MdTextField(
                                      key: Key('hard:${s.id}'),
                                      label: 'عدد الأسئلة الصعبة (اختياري)',
                                      controller: _controller(s.id),
                                      keyboardType: TextInputType.number,
                                    ),
                                  ),
                              ],
                            ),
                        ],
                      ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsetsDirectional.only(top: MdSpace.s2),
                  child: Text(
                    _error!,
                    style: MdType.bodyS.copyWith(color: c.warn),
                  ),
                ),
              const SizedBox(height: MdSpace.s3),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  MdButton(
                    key: const Key('subsetCancel'),
                    label: 'إلغاء',
                    kind: MdButtonKind.ghost,
                    onPressed: () => widget.close(null),
                  ),
                  const SizedBox(width: MdSpace.s2),
                  MdButton(
                    key: const Key('subsetDone'),
                    label: 'تم',
                    onPressed: _done,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
