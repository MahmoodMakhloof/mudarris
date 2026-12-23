import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../money/receipt_share.dart' show LinkLauncher, launchExternal;

/// The message the owner sends the new assistant.
String initialPasswordShareText(String email, String password) =>
    'تم إضافتك مساعدًا في مدرِس. البريد: $email كلمة المرور المؤقتة: $password '
    'حمّل تطبيق مدرِس وسجّل الدخول، وسيُطلب منك تغيير كلمة المرور.';

/// The wa.me link of the message: to `20` followed by [phone] without its leading 0.
/// Null without a valid phone: the temporary password is never put in a link that
/// opens the contact picker (a wrong pick would leak a login).
Uri? initialPasswordShareUri(String email, String password, String? phone) {
  final canonical = canonicalPhone(phone);
  if (canonical == null) return null;
  final text = Uri.encodeComponent(initialPasswordShareText(email, password));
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
  LinkLauncher? launch,
}) async {
  try {
    await _show(
      context,
      email: email,
      password: password,
      phone: phone,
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
    launch: launch,
    onClose: () => Navigator.of(sheetContext).pop(),
  ),
);

class InitialPasswordSheet extends StatelessWidget {
  const InitialPasswordSheet({
    super.key,
    required this.email,
    required this.password,
    required this.onClose,
    this.phone,
    this.launch,
  });

  final String email;
  final String password;
  final String? phone;
  final VoidCallback onClose;
  final LinkLauncher? launch;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final shareUri = initialPasswordShareUri(email, password, phone);
    return Material(
      color: c.surfaceRaised,
      borderRadius: const BorderRadius.vertical(
        top: Radius.circular(MdRadius.xl),
      ),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsetsDirectional.all(MdSpace.s6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'كلمة المرور المؤقتة',
                style: MdType.titleL.copyWith(color: c.text),
              ),
              const SizedBox(height: MdSpace.s2),
              Text(
                'هتظهر مرة واحدة بس. انسخها أو ابعتها دلوقتي، ومش هتقدر تشوفها تاني.',
                style: MdType.body.copyWith(color: c.textMuted),
              ),
              const SizedBox(height: MdSpace.s4),
              Text(email, style: MdType.body.copyWith(color: c.textMuted)),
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
                label: 'نسخ كلمة المرور',
                kind: MdButtonKind.secondary,
                expand: true,
                onPressed: () =>
                    Clipboard.setData(ClipboardData(text: password)),
              ),
              const SizedBox(height: MdSpace.s2),
              if (shareUri != null)
                MdButton(
                  key: const Key('sharePassword'),
                  label: 'مشاركة على واتساب',
                  kind: MdButtonKind.secondary,
                  expand: true,
                  onPressed: () => (launch ?? launchExternal)(shareUri),
                )
              else
                Text(
                  'مفيش رقم واتساب صحيح للمساعد. انسخ كلمة المرور وابعتها له بنفسك.',
                  key: const Key('noSharePhone'),
                  style: MdType.bodyS.copyWith(color: c.textMuted),
                ),
              const SizedBox(height: MdSpace.s2),
              MdButton(
                key: const Key('closeSheet'),
                label: 'تم',
                expand: true,
                onPressed: onClose,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
