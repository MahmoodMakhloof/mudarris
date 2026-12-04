import 'package:flutter/material.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/di.dart';
import '../../core/labels.dart';
import '../../core/url_opener.dart';
import '../../data/invite_link_repository.dart';

/// «ادعُ مدرس تاني»: shares the family invite text through WhatsApp. The caller
/// only builds it for a parent-scope entry.
class InviteTeacherButton extends StatefulWidget {
  const InviteTeacherButton({super.key, required this.entryId});
  final String entryId;

  @override
  State<InviteTeacherButton> createState() => _InviteTeacherButtonState();
}

class _InviteTeacherButtonState extends State<InviteTeacherButton> {
  bool _busy = false;

  void _say(String text) => ScaffoldMessenger.maybeOf(
    context,
  )?.showSnackBar(SnackBar(content: Text(text)));

  Future<void> _tap() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final link = await getIt<InviteLinkRepository>().get(widget.entryId);
      final ok = await getIt<UrlOpener>().open(whatsAppShareUri(link.text));
      if (!ok && mounted) _say(teacherWhatsappFailed);
    } on Object {
      if (mounted) _say(inviteTeacherFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => MdButton(
    key: const Key('invite-teacher'),
    label: inviteTeacherLabel,
    kind: MdButtonKind.secondary,
    icon: Icons.person_add_alt_1_rounded,
    expand: true,
    loading: _busy,
    onPressed: _tap,
  );
}
