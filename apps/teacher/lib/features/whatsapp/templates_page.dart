import 'package:flutter/material.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import 'template_vars.dart';
import 'templates_repository.dart';

/// المزيد > رسائل واتساب > نصوص الرسائل (`/more/whatsapp/templates`). Needs `send_whatsapp` (the section's
/// permission, also enforced by the router; fails closed here too). Templates are
/// kept on this device only.
class TemplatesPage extends StatelessWidget {
  const TemplatesPage({super.key, required this.templates});

  final TemplatesAccess templates;

  @override
  Widget build(BuildContext context) => PermissionGate(
    perm: kSendWhatsapp,
    child: StreamBuilder<List<WhatsAppTemplate>>(
      stream: templates.watch(),
      builder: (context, snap) {
        if (snap.hasError) {
          return const Center(
            child: MdEmptyState(title: 'مقدرناش نحمّل الرسايل الجاهزة'),
          );
        }
        final list = snap.data;
        if (list == null) {
          return const Center(child: CircularProgressIndicator());
        }
        return ListView(
          padding: const EdgeInsetsDirectional.all(MdSpace.s4),
          children: [
            Text(
              'الرسايل دي محفوظة على الموبايل ده بس. الاسم والتاريخ والباقي بيتملّوا لوحدهم وقت الإرسال.',
              style: MdType.bodyS.copyWith(
                color: MdColors.of(context).textMuted,
              ),
            ),
            const SizedBox(height: MdSpace.s3),
            MdButton(
              key: const Key('addTemplate'),
              label: 'رسالة جديدة',
              icon: Icons.add,
              expand: true,
              onPressed: () => _edit(context, null),
            ),
            const SizedBox(height: MdSpace.s3),
            MdListGroup(
              children: [
                for (final t in list)
                  MdListRow(
                    key: Key('tpl:${t.id}'),
                    leading: const MdIconTile(
                      Icons.chat_outlined,
                      section: MdSection.message,
                    ),
                    title: t.title,
                    subtitle: _arrives(t.body).replaceAll('\n', ' '),
                    subtitleLines: 3,
                    trailing:
                        t.builtin && t.body != kDefaultTemplates[t.kind]?.body
                        ? const MdPill(label: 'عدّلتها', tone: MdPillTone.soft)
                        : const Icon(Icons.edit_outlined, size: 20),
                    onTap: () => _edit(context, t),
                  ),
              ],
            ),
          ],
        );
      },
    ),
  );

  Future<void> _edit(BuildContext context, WhatsAppTemplate? t) =>
      showDialog<void>(
        context: context,
        barrierColor: MdColors.of(context).scrim,
        builder: (dialogContext) =>
            _EditDialog(templates: templates, template: t),
      );
}

String _arrives(String body) => renderTemplate(body, kSampleValues);

class _EditDialog extends StatefulWidget {
  const _EditDialog({required this.templates, required this.template});

  final TemplatesAccess templates;
  final WhatsAppTemplate? template;

  @override
  State<_EditDialog> createState() => _EditDialogState();
}

class _EditDialogState extends State<_EditDialog> {
  late final _title = TextEditingController(text: widget.template?.title);
  late final _body = TextEditingController(text: widget.template?.body);
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  void _insert(String variable) {
    final sel = _body.selection;
    final at = sel.isValid ? sel.start : _body.text.length;
    final end = sel.isValid ? sel.end : at;
    _body.value = TextEditingValue(
      text: _body.text.replaceRange(at, end, variable),
      selection: TextSelection.collapsed(offset: at + variable.length),
    );
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (mounted) Navigator.of(context).pop();
    } on TemplateInputError catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.messageAr;
        });
      }
    } on Object {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'متحفظش. جرّب تاني.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final t = widget.template;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(MdSpace.s6),
      child: MdCard(
        padding: const EdgeInsetsDirectional.all(MdSpace.s6),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                t?.title ?? 'رسالة جديدة',
                style: MdType.titleM.copyWith(color: c.text),
              ),
              const SizedBox(height: MdSpace.s3),
              if (t == null || !t.builtin) ...[
                MdTextField(
                  key: const Key('templateTitle'),
                  label: 'اسم الرسالة',
                  controller: _title,
                ),
                const SizedBox(height: MdSpace.s3),
              ],
              MdTextField(
                key: const Key('templateBody'),
                label: 'نص الرسالة',
                controller: _body,
                maxLines: 8,
                error: _error,
              ),
              const SizedBox(height: MdSpace.s2),
              Wrap(
                spacing: MdSpace.s1,
                runSpacing: MdSpace.s1,
                children: [
                  for (final v in variablesOf(t?.kind ?? TemplateKind.custom))
                    InkWell(
                      key: Key('var:$v'),
                      borderRadius: BorderRadius.circular(MdRadius.pill),
                      onTap: () => _insert(v),
                      child: MdPill(label: v, tone: MdPillTone.soft),
                    ),
                ],
              ),
              const SizedBox(height: MdSpace.s4),
              Text(
                'هتوصل كده',
                style: MdType.bodyStrong.copyWith(color: c.text),
              ),
              const SizedBox(height: MdSpace.s1),
              ListenableBuilder(
                listenable: _body,
                builder: (context, _) => Text(
                  _arrives(_body.text),
                  key: const Key('templatePreview'),
                  style: MdType.bodyS.copyWith(color: c.textMuted),
                ),
              ),
              const SizedBox(height: MdSpace.s4),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: MdSpace.s2,
                runSpacing: MdSpace.s2,
                children: [
                  if (t != null && t.builtin)
                    MdButton(
                      key: const Key('resetTemplate'),
                      label: 'استرجاع الأصلي',
                      kind: MdButtonKind.ghost,
                      onPressed: _busy
                          ? null
                          : () => _run(() => widget.templates.reset(t.id)),
                    ),
                  if (t != null && !t.builtin)
                    MdButton(
                      key: const Key('deleteTemplate'),
                      label: 'حذف',
                      kind: MdButtonKind.danger,
                      onPressed: _busy
                          ? null
                          : () => _run(() => widget.templates.delete(t.id)),
                    ),
                  MdButton(
                    label: 'إلغاء',
                    kind: MdButtonKind.ghost,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  MdButton(
                    key: const Key('saveTemplate'),
                    label: 'حفظ',
                    loading: _busy,
                    onPressed: () => _run(
                      () => t == null
                          ? widget.templates.create(
                              title: _title.text,
                              body: _body.text,
                            )
                          : widget.templates.save(
                              t.copyWith(
                                title: t.builtin ? null : _title.text,
                                body: _body.text,
                              ),
                            ),
                    ),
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
