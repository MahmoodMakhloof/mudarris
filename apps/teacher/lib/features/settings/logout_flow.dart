import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../data/session/session_outbox.dart';
import '../../data/sync/command_specs.dart';
import '../auth/auth_cubit.dart';

/// The word the owner types to confirm dropping unsent commands.
const kForceWord = 'حذف';

bool _sameCommands(List<PendingCommand> a, List<PendingCommand> b) =>
    a.length == b.length &&
    [for (var i = 0; i < a.length; i++) a[i].commandId == b[i].commandId]
        .every((x) => x);

/// Logout for every signed-in role (ruling P3-LOGOUT). With unsent commands it
/// runs the typed-confirmation force logout (P3-6, P3-22): list, typed word,
/// second confirmation, a fresh look at the outbox, then the sanctioned drop.
/// Every dialog pops its own route (root navigator), not the page's branch.
Future<void> showLogoutFlow(BuildContext context) async {
  final auth = context.read<AuthCubit>();
  List<PendingCommand> entries;
  try {
    await auth.logout();
    return;
  } on OutboxNotEmpty catch (e) {
    entries = e.entries;
  }
  while (true) {
    if (!context.mounted) return;
    final typed = await showDialog<bool>(
      context: context,
      barrierColor: MdColors.of(context).scrim,
      builder: (_) => _DroppedListDialog(entries: entries),
    );
    if (typed != true || !context.mounted) return;
    final sure = await showMdDialog<bool>(
      context,
      title: 'تأكيد أخير',
      body:
          'هيتم حذف ${entries.length} عملية نهائيًا وتسجيل الخروج. مفيش رجوع في ده.',
      actions: [
        MdButton(
          key: const Key('forceBack'),
          label: 'رجوع',
          kind: MdButtonKind.ghost,
          onPressed: () => Navigator.of(context, rootNavigator: true).pop(false),
        ),
        MdButton(
          key: const Key('forceFinal'),
          label: 'احذف وسجّل الخروج',
          kind: MdButtonKind.danger,
          onPressed: () => Navigator.of(context, rootNavigator: true).pop(true),
        ),
      ],
    );
    if (sure != true) return;
    // The outbox may have changed while the dialogs were open.
    try {
      await auth.logout();
      return;
    } on OutboxNotEmpty catch (fresh) {
      if (_sameCommands(entries, fresh.entries)) {
        await auth.logout(force: true);
        return;
      }
      entries = fresh.entries;
    }
  }
}

/// Payments first (amounts in bold), then the rest, each group in send order.
List<PendingCommand> paymentsFirst(List<PendingCommand> entries) => [
  ...entries.where((c) => c.type == 'payment.record'),
  ...entries.where((c) => c.type != 'payment.record'),
];

String _lineOf(PendingCommand c) {
  final label = commandLabelAr(c.type);
  if (c.type != 'payment.record') return label;
  try {
    final p = (jsonDecode(c.payload) as Map).cast<String, dynamic>();
    final amount = Money.parse(p['amount']! as String);
    return '$label - ${AmountText.label(amount)}';
  } on Object {
    return label;
  }
}

class _DialogFrame extends StatelessWidget {
  const _DialogFrame({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: Colors.transparent,
    elevation: 0,
    insetPadding: const EdgeInsets.all(MdSpace.s6),
    child: Material(
      color: MdColors.of(context).surfaceRaised,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(MdRadius.xl),
        side: BorderSide(color: MdColors.of(context).hairline),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.all(MdSpace.s6),
        child: child,
      ),
    ),
  );
}

class _DroppedListDialog extends StatefulWidget {
  const _DroppedListDialog({required this.entries});

  final List<PendingCommand> entries;

  @override
  State<_DroppedListDialog> createState() => _DroppedListDialogState();
}

class _DroppedListDialogState extends State<_DroppedListDialog> {
  final _word = TextEditingController();

  @override
  void dispose() {
    _word.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final ordered = paymentsFirst(widget.entries);
    return _DialogFrame(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('عمليات لم تُرسل بعد', style: MdType.titleL.copyWith(color: c.text)),
          const SizedBox(height: MdSpace.s2),
          Text(
            'فيه ${widget.entries.length} عملية لسه ما اتبعتتش للسيرفر. لو سجّلت الخروج دلوقتي هتتحذف ومش هتتسجل.',
            style: MdType.body.copyWith(color: c.textMuted),
          ),
          const SizedBox(height: MdSpace.s3),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                key: const Key('droppedList'),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final e in ordered)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s1),
                      child: Text(
                        _lineOf(e),
                        style: e.type == 'payment.record'
                            ? MdType.bodyStrong.copyWith(
                                color: c.warn,
                                fontWeight: FontWeight.w700,
                              )
                            : MdType.body.copyWith(color: c.text),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: MdSpace.s4),
          MdTextField(
            key: const Key('forceWord'),
            label: 'اكتب كلمة $kForceWord للمتابعة',
            controller: _word,
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: MdSpace.s4),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: MdSpace.s2,
            runSpacing: MdSpace.s2,
            children: [
              MdButton(
                key: const Key('forceCancel'),
                label: 'إلغاء',
                kind: MdButtonKind.ghost,
                onPressed: () => Navigator.of(context, rootNavigator: true).pop(false),
              ),
              MdButton(
                key: const Key('forceContinue'),
                label: 'متابعة',
                kind: MdButtonKind.danger,
                onPressed: _word.text.trim() == kForceWord
                    ? () => Navigator.of(context, rootNavigator: true).pop(true)
                    : null,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
