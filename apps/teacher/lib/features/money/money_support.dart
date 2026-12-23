import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../core/teacher_copy.dart';
import '../../data/repos/profile_repository.dart';
import '../../data/repos/students_repository.dart';

/// The teacher's title (for the receipt), once the profile has loaded. Null when
/// there is no profile layer or no profile row yet; the receipt is then not offered.
Future<TeacherCopy?> loadTeacherCopy(ProfileAccess? profile) async {
  if (profile == null) return null;
  try {
    final row = await profile.watch().firstWhere((r) => r != null);
    return TeacherCopy(row!);
  } on Object {
    return null;
  }
}

/// Student names and rows by id, from the live student list.
class StudentsById extends StatelessWidget {
  const StudentsById({
    super.key,
    required this.students,
    required this.builder,
  });

  final StudentsAccess students;
  final Widget Function(BuildContext context, Map<String, StudentEntry> byId)
  builder;

  @override
  Widget build(BuildContext context) => StreamBuilder<List<StudentEntry>>(
    stream: students.watch(),
    builder: (context, snap) => builder(context, {
      for (final e in snap.data ?? const <StudentEntry>[]) e.student.id: e,
    }),
  );
}

/// Opens a money dialog over the ROOT navigator. The widget [builder] returns
/// sits inside the dialog route, so it pops with its own context.
Future<T?> showMoneyDialog<T>(BuildContext context, WidgetBuilder builder) =>
    showDialog<T>(
      context: context,
      barrierColor: MdColors.of(context).scrim,
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.all(MdSpace.s4),
        child: Builder(builder: builder),
      ),
    );

/// The common frame of a money dialog: title, scrolling [children], [actions].
class MoneyDialogShell extends StatelessWidget {
  const MoneyDialogShell({
    super.key,
    required this.title,
    required this.content,
    required this.actions,
  });

  final String title;
  final List<Widget> content;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: title,
      child: Material(
        color: c.surfaceRaised,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MdRadius.xl),
          side: BorderSide(color: c.hairline),
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsetsDirectional.all(MdSpace.s6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: MdType.titleL.copyWith(color: c.text)),
              const SizedBox(height: MdSpace.s3),
              ...content,
              const SizedBox(height: MdSpace.s6),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: MdSpace.s2,
                runSpacing: MdSpace.s2,
                children: actions,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A yes/no dialog. Resolves true only on the confirm button; the buttons pop
/// with the dialog's own context.
Future<bool> showMoneyConfirm(
  BuildContext context, {
  required String title,
  required String body,
  required String confirmLabel,
  String cancelLabel = 'إلغاء',
  bool danger = false,
}) async {
  final ok = await showMoneyDialog<bool>(
    context,
    (dialogContext) => MoneyDialogShell(
      title: title,
      content: [
        Text(
          body,
          key: const Key('confirmBody'),
          style: MdType.body.copyWith(color: MdColors.of(dialogContext).text),
        ),
      ],
      actions: [
        MdButton(
          key: const Key('confirmNo'),
          label: cancelLabel,
          kind: MdButtonKind.ghost,
          onPressed: () => Navigator.of(dialogContext).pop(false),
        ),
        MdButton(
          key: const Key('confirmYes'),
          label: confirmLabel,
          kind: danger ? MdButtonKind.danger : MdButtonKind.primary,
          onPressed: () => Navigator.of(dialogContext).pop(true),
        ),
      ],
    ),
  );
  return ok == true;
}
