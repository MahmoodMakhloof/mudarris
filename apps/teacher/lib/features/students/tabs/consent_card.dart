import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../../core/day_label.dart';

String _how(ConsentSource? s) => switch (s) {
  ConsentSource.registration => 'من صفحة التسجيل',
  ConsentSource.link => 'من اللينك',
  ConsentSource.familyApp => 'من تطبيق العائلة',
  ConsentSource.paper => 'على ورقة ممضية',
  ConsentSource.unknown || null => '',
};

/// «موافقة ولي الأمر» on the family tab: where the guardian stands with the student's data being kept, and what the teacher
/// can do about it. Drawn only while guardians are asked at all.
class ConsentCard extends StatelessWidget {
  const ConsentCard({
    super.key,
    required this.state,
    required this.busy,
    required this.onLink,
    required this.onPaper,
    required this.onPrint,
    required this.onWithdraw,
  });

  final ConsentState state;
  final bool busy;

  /// Sends him the link; null without a profile to sign the message.
  final VoidCallback? onLink;

  /// A signed paper is in the teacher's hand, or a consent is taken back; null without `edit_students`.
  final VoidCallback? onPaper;
  final VoidCallback? onWithdraw;
  final VoidCallback onPrint;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final given = state.status == ConsentStatus.given;
    final withdrawn = state.status == ConsentStatus.withdrawn;
    final day = state.at == null ? '' : fullDayAr(state.at!.substring(0, 10));
    return MdCard(
      key: const Key('consentCard'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'موافقة ولي الأمر',
                  style: MdType.titleM.copyWith(color: c.text),
                ),
              ),
              MdPill(
                label: given
                    ? 'وافق'
                    : withdrawn
                    ? 'سحبها'
                    : 'لسه',
                tone: given
                    ? MdPillTone.ok
                    : withdrawn
                    ? MdPillTone.warn
                    : MdPillTone.caution,
              ),
            ],
          ),
          const SizedBox(height: MdSpace.s1),
          Text(
            given
                ? [
                    ?state.guardianName,
                    day,
                    _how(state.source),
                  ].where((s) => s.isNotEmpty).join('، ')
                : withdrawn
                ? 'سحب موافقته يوم $day. لو مش عايز بيانات الطالب تفضل عندك، امسح الطالب.'
                : 'القانون بيطلب موافقته على تسجيل بيانات الطالب. ابعتله اللينك يوافق من موبايله، أو خليه يمضي ورقة.',
            style: MdType.body.copyWith(color: c.textMuted),
          ),
          const SizedBox(height: MdSpace.s3),
          if (given)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: onWithdraw == null
                  ? const SizedBox.shrink()
                  : MdButton(
                      key: const Key('withdrawConsent'),
                      label: 'سحب الموافقة',
                      kind: MdButtonKind.ghost,
                      dense: true,
                      loading: busy,
                      onPressed: onWithdraw,
                    ),
            )
          else ...[
            if (onLink != null) ...[
              MdButton(
                key: const Key('sendConsent'),
                label: 'ابعتله اللينك',
                icon: Icons.send_outlined,
                expand: true,
                onPressed: busy ? null : onLink,
              ),
              const SizedBox(height: MdSpace.s2),
            ],
            Row(
              children: [
                if (onPaper != null) ...[
                  Expanded(
                    child: MdButton(
                      key: const Key('paperConsent'),
                      label: 'معايا ورقة ممضية',
                      kind: MdButtonKind.ghost,
                      loading: busy,
                      onPressed: onPaper,
                    ),
                  ),
                  const SizedBox(width: MdSpace.s2),
                ],
                Expanded(
                  child: MdButton(
                    key: const Key('printConsent'),
                    label: 'اطبع الورقة',
                    icon: Icons.print_outlined,
                    kind: MdButtonKind.ghost,
                    onPressed: onPrint,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Asks for the name on the signed paper. Resolves to it (empty when left out), or null when called off.
class PaperConsentDialog extends StatefulWidget {
  const PaperConsentDialog({super.key});

  @override
  State<PaperConsentDialog> createState() => _PaperConsentDialogState();
}

class _PaperConsentDialogState extends State<PaperConsentDialog> {
  final _name = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    if (name.length == 1) {
      setState(() => _error = 'اكتب الاسم زي ما هو في الورقة، أو سيبه فاضي.');
      return;
    }
    Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(MdSpace.s6),
      child: MdCard(
        padding: const EdgeInsetsDirectional.all(MdSpace.s6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'الورقة معاك وممضية؟',
              style: MdType.headline.copyWith(color: c.text),
            ),
            const SizedBox(height: MdSpace.s2),
            Text(
              'احتفظ بيها عندك. هنسجّل إنك استلمتها، وباسمك.',
              style: MdType.body.copyWith(color: c.textMuted),
            ),
            const SizedBox(height: MdSpace.s4),
            MdTextField(
              key: const Key('guardianName'),
              label: 'اسم ولي الأمر (اختياري)',
              controller: _name,
              error: _error,
              maxLength: 80,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _save(),
            ),
            const SizedBox(height: MdSpace.s4),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: MdSpace.s2,
              runSpacing: MdSpace.s2,
              children: [
                MdButton(
                  label: 'إلغاء',
                  kind: MdButtonKind.ghost,
                  onPressed: () => Navigator.of(context).pop(),
                ),
                MdButton(
                  key: const Key('savePaperConsent'),
                  label: 'سجّل الموافقة',
                  onPressed: _save,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
