import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../core/labels.dart';
import '../../data/consents.dart';

/// What a guardian reads before he agrees to his children's data being kept, his name, and his yes. One page for every child
/// and teacher it is still missing for. «مش دلوقتي» closes it: the app works the same without an answer.
class ConsentPage extends StatefulWidget {
  const ConsentPage({super.key, required this.due, required this.consents});

  final List<ConsentDue> due;
  final Consents consents;

  @override
  State<ConsentPage> createState() => _ConsentPageState();
}

class _ConsentPageState extends State<ConsentPage> {
  final _name = TextEditingController();
  late List<ConsentDue> _due = widget.due;
  bool _agree = false;
  bool _busy = false;
  String? _nameError;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = _name.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    setState(() {
      _nameError = name.length < 2 ? consentNameMissing : null;
      _error = _agree ? null : consentTickMissing;
    });
    if (_nameError != null || !_agree || _busy) return;
    setState(() => _busy = true);
    final r = await widget.consents.give(_due, name);
    if (!mounted) return;
    if (r.left.isEmpty) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(const SnackBar(content: Text(consentDone)));
      Navigator.of(context).pop();
      return;
    }
    final changed =
        r.error is ApiException &&
        (r.error! as ApiException).code == 'consent_changed';
    setState(() {
      _busy = false;
      _due = r.left;
      if (changed) _agree = false;
      _error = changed ? consentChanged : consentFailed;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return Scaffold(
      appBar: const MdAppBar(title: consentTitle),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsetsDirectional.fromSTEB(20, 20, 20, 24),
          children: [
            Text(consentFor, style: MdType.body.copyWith(color: c.textMuted)),
            const SizedBox(height: MdSpace.s2),
            for (final d in _due)
              Padding(
                key: Key('due:${d.entry.entryId}'),
                padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s1),
                child: Text(
                  consentChild(d.entry.studentName, d.entry.tenantName),
                  style: MdType.titleM.copyWith(color: c.text),
                ),
              ),
            const SizedBox(height: MdSpace.s3),
            MdCard(
              child: Text(
                _due.first.ask.text,
                key: const Key('consentText'),
                style: MdType.body.copyWith(color: c.text, height: 1.8),
              ),
            ),
            const SizedBox(height: MdSpace.s5),
            MdTextField(
              key: const Key('guardianName'),
              label: consentName,
              controller: _name,
              error: _nameError,
              enabled: !_busy,
              keyboardType: TextInputType.name,
              textInputAction: TextInputAction.done,
              inputFormatters: [LengthLimitingTextInputFormatter(80)],
            ),
            const SizedBox(height: MdSpace.s2),
            CheckboxListTile(
              key: const Key('agree'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _agree,
              onChanged: _busy
                  ? null
                  : (v) => setState(() {
                      _agree = v ?? false;
                      if (_agree) _error = null;
                    }),
              title: Text(
                consentTick,
                style: MdType.body.copyWith(color: c.text),
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsetsDirectional.only(top: MdSpace.s1),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _error!,
                    key: const Key('consentError'),
                    style: MdType.bodyS.copyWith(color: c.warn),
                  ),
                ),
              ),
            const SizedBox(height: MdSpace.s4),
            MdButton(
              key: const Key('consentYes'),
              label: consentYes,
              expand: true,
              loading: _busy,
              onPressed: _submit,
            ),
            const SizedBox(height: MdSpace.s2),
            MdButton(
              key: const Key('consentLater'),
              label: consentLater,
              kind: MdButtonKind.ghost,
              expand: true,
              onPressed: _busy ? null : () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ),
    );
  }
}
