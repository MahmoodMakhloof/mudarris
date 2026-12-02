import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/permission_gate.dart';
import '../../data/session/session_outbox.dart';
import '../../data/sync/command_specs.dart';
import '../auth/auth_cubit.dart';
import 'settings_widgets.dart';
import 'staff_settings_entry.dart';

/// Nested settings routes, matched by section prefix in the router.
const kSettingsRoutes = {
  '/more/settings/profile',
  '/more/settings/teaching',
  '/more/settings/billing',
  '/more/settings/exemptions',
  '/more/settings/notifications',
  '/more/settings/links',
  '/more/settings/lan',
};

/// The word the owner types to confirm dropping unsent commands.
const kForceWord = 'حذف';

/// Settings home: the setting groups, staff entry and the logout row. Logout
/// owns the typed-confirmation force logout (rulings P3-6 and P3-22).
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.onOpen});

  final void Function(String route) onOpen;

  Widget _row(String title, String sub, IconData icon, String route) => Padding(
    padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
    child: Builder(
      builder: (context) => MdListRow(
        title: title,
        subtitle: sub,
        leading: Icon(icon, color: MdColors.of(context).textMuted),
        trailing: const Icon(Icons.chevron_left),
        onTap: () => onOpen(route),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('الإعدادات')),
    body: ListView(
      padding: const EdgeInsetsDirectional.all(MdSpace.s4),
      children: [
        PermissionGate(
          perm: kManageSettings,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _row('بيانات الحساب', 'الاسم واللقب والتواصل', Icons.person_outline, '/more/settings/profile'),
              _row('المواد والمراحل', 'ما تدرّسه', Icons.menu_book_outlined, '/more/settings/teaching'),
              _row('قواعد الحساب والفواتير', 'يوم الفاتورة وخصم الإخوة', Icons.receipt_long_outlined, '/more/settings/billing'),
              _row('أسباب الإعفاء', 'أسباب الإعفاء من المصاريف', Icons.volunteer_activism_outlined, '/more/settings/exemptions'),
              _row('الإشعارات', 'الملخص اليومي وساعات الهدوء', Icons.notifications_outlined, '/more/settings/notifications'),
              _row('الروابط والرابط العام', 'صفحتك العامة وحساباتك', Icons.link, '/more/settings/links'),
              _row('سر شبكة الامتحانات', 'للامتحانات على الشبكة المحلية', Icons.wifi_lock_outlined, '/more/settings/lan'),
              Padding(
                padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
                child: StaffSettingsEntry(onOpen: onOpen),
              ),
            ],
          ),
        ),
        const SizedBox(height: MdSpace.s4),
        MdButton(
          label: 'تسجيل الخروج',
          kind: MdButtonKind.danger,
          icon: Icons.logout,
          expand: true,
          onPressed: () => _logout(context),
        ),
      ],
    ),
  );

  Future<void> _logout(BuildContext context) async {
    final auth = context.read<AuthCubit>();
    try {
      await auth.logout();
    } on OutboxNotEmpty catch (e) {
      if (!context.mounted) return;
      await _forceLogout(context, auth, e);
    }
  }

  Future<void> _forceLogout(
    BuildContext context,
    AuthCubit auth,
    OutboxNotEmpty e,
  ) async {
    final typed = await showDialog<bool>(
      context: context,
      barrierColor: MdColors.of(context).scrim,
      builder: (_) => _DroppedListDialog(entries: e.entries),
    );
    if (typed != true || !context.mounted) return;
    final sure = await showMdDialog<bool>(
      context,
      title: 'تأكيد أخير',
      body:
          'هيتم حذف ${e.entries.length} عملية نهائيًا وتسجيل الخروج. مفيش رجوع في ده.',
      actions: [
        MdButton(
          key: const Key('forceBack'),
          label: 'رجوع',
          kind: MdButtonKind.ghost,
          onPressed: () => Navigator.of(context).pop(false),
        ),
        MdButton(
          key: const Key('forceFinal'),
          label: 'احذف وسجّل الخروج',
          kind: MdButtonKind.danger,
          onPressed: () => Navigator.of(context).pop(true),
        ),
      ],
    );
    if (sure != true) return;
    await auth.logout(force: true);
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
                onPressed: () => Navigator.of(context).pop(false),
              ),
              MdButton(
                key: const Key('forceContinue'),
                label: 'متابعة',
                kind: MdButtonKind.danger,
                onPressed: _word.text.trim() == kForceWord
                    ? () => Navigator.of(context).pop(true)
                    : null,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
