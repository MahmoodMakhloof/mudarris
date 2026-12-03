import 'package:flutter/material.dart';
import 'package:mudarris_design/mudarris_design.dart';

/// A two-button confirm dialog whose buttons pop with the dialog builder's own
/// context (never the page's: inside a StatefulShellBranch the outer context points
/// at the wrong navigator). Returns `true` only on the confirm button.
Future<bool?> showMdConfirm(
  BuildContext context, {
  required String title,
  String? body,
  required String confirmLabel,
  String cancelLabel = 'إلغاء',
  MdButtonKind confirmKind = MdButtonKind.primary,
  Key? confirmKey,
  Key? cancelKey,
}) => showDialog<bool>(
  context: context,
  barrierColor: MdColors.of(context).scrim,
  builder: (dialogContext) => Dialog(
    backgroundColor: Colors.transparent,
    elevation: 0,
    insetPadding: const EdgeInsets.all(MdSpace.s6),
    child: MdDialog(
      title: title,
      body: body,
      actions: [
        MdButton(
          key: cancelKey,
          label: cancelLabel,
          kind: MdButtonKind.ghost,
          onPressed: () => Navigator.of(dialogContext).pop(false),
        ),
        MdButton(
          key: confirmKey,
          label: confirmLabel,
          kind: confirmKind,
          onPressed: () => Navigator.of(dialogContext).pop(true),
        ),
      ],
    ),
  ),
);
