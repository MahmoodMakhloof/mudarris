import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../core/labels.dart';

/// Where the teacher takes transfers, each with a button that copies it (or opens it, when it is a link). The money goes to him
/// directly: the app only says where.
class PayToCard extends StatelessWidget {
  const PayToCard(this.payTo, {super.key, required this.onOpen});

  final PayTo payTo;

  /// Opens an InstaPay link.
  final void Function(String link) onOpen;

  Future<void> _copy(BuildContext context, String value) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    await Clipboard.setData(ClipboardData(text: value));
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('$payToCopied: $value')));
  }

  @override
  Widget build(BuildContext context) {
    final PayTo(:wallet, :instapay) = payTo;
    final link = instapay != null && instapay.startsWith('https://');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MdListGroup(
          children: [
            if (wallet != null)
              _Row(
                key: const Key('payWallet'),
                icon: Icons.smartphone_rounded,
                label: payToWallet,
                value: wallet,
                action: payToCopy,
                onTap: () => _copy(context, wallet),
              ),
            if (instapay != null)
              _Row(
                key: const Key('payInstapay'),
                icon: Icons.account_balance_outlined,
                label: payToInstapay,
                value: link ? instapay.replaceFirst('https://', '') : instapay,
                action: link ? payToOpen : payToCopy,
                onTap: () => link ? onOpen(instapay) : _copy(context, instapay),
              ),
          ],
        ),
        const SizedBox(height: MdSpace.s2),
        Text(
          payToAfter,
          style: MdType.bodyS.copyWith(color: MdColors.of(context).textMuted),
        ),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    required this.action,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String value;
  final String action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 10, 12),
        child: Row(
          children: [
            MdIconTile(icon, section: MdSection.money, size: 42),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: MdType.bodyS.copyWith(color: c.textMuted)),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      value,
                      textDirection: TextDirection.ltr,
                      style: MdType.titleM.copyWith(color: c.text),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: MdSpace.s2),
            MdButton(
              label: action,
              kind: MdButtonKind.secondary,
              dense: true,
              onPressed: onTap,
            ),
          ],
        ),
      ),
    );
  }
}
