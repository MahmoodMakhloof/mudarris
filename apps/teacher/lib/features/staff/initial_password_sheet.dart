import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../money/receipt_share.dart' show LinkLauncher, launchExternal;

/// The message the owner sends the new assistant, or one who forgot his password ([again]).
String initialPasswordShareText(
  String email,
  String password, {
  bool again = false,
}) => again
    ? 'دي كلمة سر جديدة لحسابك على مدرِس. الإيميل: $email كلمة السر المؤقتة: $password '
          'سجّل الدخول بيها، وهيطلب منك تغيّرها.'
    : 'بقيت مساعد على مدرِس. الإيميل: $email كلمة السر المؤقتة: $password '
          'نزّل تطبيق مدرِس وسجّل الدخول، وهيطلب منك تغيّر كلمة السر.';

/// The wa.me link of the message: to `20` followed by [phone] without its leading 0.
/// Null without a valid phone: the temporary password is never put in a link that
/// opens the contact picker (a wrong pick would leak a login).
Uri? initialPasswordShareUri(
  String email,
  String password,
  String? phone, {
  bool again = false,
}) {
  final canonical = canonicalPhone(phone);
  if (canonical == null) return null;
  final text = Uri.encodeComponent(
    initialPasswordShareText(email, password, again: again),
  );
  return Uri.parse('https://wa.me/20${canonical.substring(1)}?text=$text');
}

/// Shows the initial password ONCE, then forgets it. The password exists only in this
/// sheet's widget: it is not kept by the form, not stored, not logged. Closing the sheet
/// destroys it; nothing can reopen it.
Future<void> showInitialPasswordSheet(
  BuildContext context, {
  required String email,
  required String password,
  String? phone,
  bool again = false,
  LinkLauncher? launch,
}) async {
  try {
    await _show(
      context,
      email: email,
      password: password,
      phone: phone,
      again: again,
      launch: launch,
    );
  } finally {
    // Not awaited: the form must not wait on the platform clipboard to move on.
    unawaited(clearClipboardIfHolds(password));
  }
}

/// Empties the clipboard when it still holds [password] (the owner may have copied
/// something else since; that is left alone). Best effort: a platform that refuses
/// clipboard access just keeps its clipboard.
Future<void> clearClipboardIfHolds(String password) async {
  try {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (data?.text == password) {
      await Clipboard.setData(const ClipboardData(text: ''));
    }
  } on Object {
    // Nothing more can be done.
  }
}

Future<void> _show(
  BuildContext context, {
  required String email,
  required String password,
  required bool again,
  String? phone,
  LinkLauncher? launch,
}) => showModalBottomSheet<void>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  isDismissible: false,
  enableDrag: false,
  backgroundColor: Colors.transparent,
  barrierColor: MdColors.of(context).scrim,
  builder: (sheetContext) => InitialPasswordSheet(
    email: email,
    password: password,
    phone: phone,
    again: again,
    launch: launch,
    onClose: () => Navigator.of(sheetContext).pop(),
  ),
);

class InitialPasswordSheet extends StatefulWidget {
  const InitialPasswordSheet({
    super.key,
    required this.email,
    required this.password,
    required this.onClose,
    this.phone,
    this.again = false,
    this.launch,
  });

  final String email;
  final String password;

  /// The number typed in the form. Without a valid one the sheet asks for it: it is needed for this message only and is
  /// not kept.
  final String? phone;

  /// A member who had a password before.
  final bool again;
  final VoidCallback onClose;
  final LinkLauncher? launch;

  @override
  State<InitialPasswordSheet> createState() => _InitialPasswordSheetState();
}

class _InitialPasswordSheetState extends State<InitialPasswordSheet> {
  late final _phone = TextEditingController(text: widget.phone);
  late final bool _askPhone = canonicalPhone(widget.phone) == null;

  @override
  void dispose() {
    _phone.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final password = widget.password;
    final shareUri = initialPasswordShareUri(
      widget.email,
      password,
      _phone.text,
      again: widget.again,
    );
    return Material(
      color: c.surfaceRaised,
      borderRadius: const BorderRadius.vertical(
        top: Radius.circular(MdRadius.xl),
      ),
      child: SafeArea(
        child: SingleChildScrollView(
          // Over the keyboard, while the number is typed.
          padding: const EdgeInsets.all(MdSpace.s6).copyWith(
            bottom: MdSpace.s6 + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'كلمة السر المؤقتة',
                style: MdType.titleL.copyWith(color: c.text),
              ),
              const SizedBox(height: MdSpace.s2),
              Text(
                'هتظهر مرة واحدة بس. انسخها أو ابعتها دلوقتي، ومش هتقدر تشوفها تاني.',
                style: MdType.body.copyWith(color: c.textMuted),
              ),
              const SizedBox(height: MdSpace.s4),
              Text(
                widget.email,
                style: MdType.body.copyWith(color: c.textMuted),
              ),
              const SizedBox(height: MdSpace.s2),
              Directionality(
                textDirection: TextDirection.ltr,
                child: SelectableText(
                  password,
                  key: const Key('initialPassword'),
                  style: MdType.titleL.copyWith(color: c.text),
                ),
              ),
              const SizedBox(height: MdSpace.s4),
              MdButton(
                key: const Key('copyPassword'),
                label: 'نسخ كلمة السر',
                kind: MdButtonKind.secondary,
                expand: true,
                onPressed: () =>
                    Clipboard.setData(ClipboardData(text: password)),
              ),
              if (_askPhone) ...[
                const SizedBox(height: MdSpace.s4),
                MdTextField(
                  key: const Key('sharePhone'),
                  label: 'موبايله، عشان تبعتهاله على واتساب',
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  textDirection: TextDirection.ltr,
                  onChanged: (_) => setState(() {}),
                ),
              ],
              const SizedBox(height: MdSpace.s2),
              MdButton(
                key: const Key('sharePassword'),
                label: 'مشاركة على واتساب',
                kind: MdButtonKind.secondary,
                expand: true,
                onPressed: shareUri == null
                    ? null
                    : () => (widget.launch ?? launchExternal)(shareUri),
              ),
              const SizedBox(height: MdSpace.s2),
              MdButton(
                key: const Key('closeSheet'),
                label: 'تم',
                expand: true,
                onPressed: widget.onClose,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
