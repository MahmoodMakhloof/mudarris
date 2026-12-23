import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../../app/permission_gate.dart';
import '../../../data/repos/access_codes_repository.dart';
import '../../settings/settings_widgets.dart';
import '../student_tabs.dart';

const kManageAccessCodes = 'manage_access_codes';

/// The family's two codes (parent and student), their devices, rotation and
/// WhatsApp sharing. Online only; needs `manage_access_codes`.
final StudentTab familyAccessTab = StudentTab(
  id: 'family_access',
  icon: Icons.family_restroom_outlined,
  section: MdSection.message,
  title: 'العائلة',
  permission: kManageAccessCodes,
  builder: (context, ctx) => FamilyAccessTab(ctx: ctx),
);

class FamilyAccessTab extends StatelessWidget {
  const FamilyAccessTab({super.key, required this.ctx});

  final StudentTabContext ctx;

  @override
  Widget build(BuildContext context) => PermissionGate(
    perm: kManageAccessCodes,
    child: ctx.accessCodes == null
        ? const Center(child: Text('الخدمة غير متاحة الآن.'))
        : _Body(ctx: ctx, api: ctx.accessCodes!),
  );
}

class _Body extends StatefulWidget {
  const _Body({required this.ctx, required this.api});

  final StudentTabContext ctx;
  final AccessCodesAccess api;

  @override
  State<_Body> createState() => _BodyState();
}

class _BodyState extends State<_Body> {
  AccessCodes? _codes;
  List<FamilyDevice> _devices = const [];
  bool _loading = true;
  String? _error;
  String? _devicesError;
  AccessScope? _busy;

  String get _id => widget.ctx.student.id;

  @override
  void initState() {
    super.initState();
    _load();
  }

  static String _message(Object e) => e is ApiException
      ? (e.status == 0 ? 'لا يوجد اتصال بالإنترنت.' : errorMessageAr(e.code))
      : 'تعذّر تحميل الأكواد. حاول مرة أخرى.';

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final codes = await widget.api.codes(_id);
      if (!mounted) return;
      setState(() {
        _codes = codes;
        _loading = false;
      });
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _error = _message(e);
          _loading = false;
        });
      }
      return;
    }
    await _loadDevices();
  }

  /// A failing devices call never hides the codes: the devices section alone
  /// shows the error.
  Future<void> _loadDevices() async {
    try {
      final devices = await widget.api.devices(_id);
      if (mounted) {
        setState(() {
          _devices = devices;
          _devicesError = null;
        });
      }
    } on Object catch (e) {
      if (mounted) setState(() => _devicesError = _message(e));
    }
  }

  Future<void> _rotate(AccessScope scope) async {
    final who = scope == AccessScope.parent ? 'ولي الأمر' : 'الطالب';
    final ok = await showDialog<bool>(
      context: context,
      barrierColor: MdColors.of(context).scrim,
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        child: MdDialog(
          title: 'تغيير كود $who؟',
          body: 'سيتوقف الكود الحالي، ويُسجَّل خروج أجهزة $who المربوطة به.',
          actions: [
            MdButton(
              label: 'إلغاء',
              kind: MdButtonKind.ghost,
              onPressed: () => Navigator.of(dialogContext).pop(false),
            ),
            MdButton(
              key: const Key('confirmRotate'),
              label: 'تغيير',
              kind: MdButtonKind.danger,
              onPressed: () => Navigator.of(dialogContext).pop(true),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = scope);
    try {
      await widget.api.rotate(_id, scope);
      await _load();
    } on Object catch (e) {
      _snack(_message(e));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _revoke(FamilyDevice d) async {
    try {
      await widget.api.revoke(_id, d.id);
      if (mounted) {
        setState(
          () => _devices = [
            for (final x in _devices)
              if (x.id != d.id) x,
          ],
        );
      }
    } on Object catch (e) {
      _snack(_message(e));
    }
  }

  Future<void> _share(AccessScope scope) async {
    final codes = _codes;
    final copy = widget.ctx.copy;
    if (codes == null || copy == null) return;
    final ok = await shareCodesViaWhatsApp(
      widget.ctx.student,
      codes,
      copy,
      scope: scope,
      launch: widget.ctx.launch,
    );
    if (!ok) _snack('تعذّر فتح واتساب.');
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(m)));
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    if (_loading) return const Center(child: CircularProgressIndicator());
    final codes = _codes;
    if (codes == null) {
      return Center(
        child: MdEmptyState(
          title: _error ?? 'تعذّر تحميل الأكواد.',
          action: MdButton(
            key: const Key('retry'),
            label: 'إعادة المحاولة',
            onPressed: _load,
          ),
        ),
      );
    }
    Widget codeCard(AccessScope scope, String title, String code) => MdCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: MdType.caption.copyWith(color: c.textMuted)),
          const SizedBox(height: MdSpace.s1),
          Row(
            children: [
              Expanded(
                child: SelectableText(
                  code,
                  key: Key('code:${scope.name}'),
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.start,
                  style: MdType.titleM.copyWith(color: c.text),
                ),
              ),
              IconButton(
                key: Key('copy:${scope.name}'),
                tooltip: 'نسخ',
                icon: const Icon(Icons.copy_outlined),
                onPressed: () => Clipboard.setData(ClipboardData(text: code)),
              ),
            ],
          ),
          const SizedBox(height: MdSpace.s2),
          Row(
            children: [
              if (widget.ctx.copy != null)
                Expanded(
                  child: MdButton(
                    key: Key('share:${scope.name}'),
                    label: 'إرسال واتساب',
                    icon: Icons.send_outlined,
                    onPressed: () => _share(scope),
                  ),
                ),
              if (widget.ctx.copy != null) const SizedBox(width: MdSpace.s2),
              Expanded(
                child: MdButton(
                  key: Key('rotate:${scope.name}'),
                  label: 'تغيير الكود',
                  kind: MdButtonKind.ghost,
                  loading: _busy == scope,
                  onPressed: _busy == null ? () => _rotate(scope) : null,
                ),
              ),
            ],
          ),
        ],
      ),
    );

    return ListView(
      padding: const EdgeInsetsDirectional.all(MdSpace.s4),
      children: [
        codeCard(AccessScope.parent, 'كود ولي الأمر', codes.parent),
        const SizedBox(height: MdSpace.s3),
        codeCard(AccessScope.student, 'كود الطالب', codes.student),
        const SizedBox(height: MdSpace.s4),
        const SectionTitle('الأجهزة المربوطة'),
        const SizedBox(height: MdSpace.s2),
        if (_devicesError != null)
          Row(
            key: const Key('devicesError'),
            children: [
              Expanded(
                child: Text(
                  _devicesError!,
                  style: MdType.bodyS.copyWith(color: c.warn),
                ),
              ),
              MdButton(
                key: const Key('retryDevices'),
                label: 'إعادة المحاولة',
                kind: MdButtonKind.ghost,
                onPressed: _loadDevices,
              ),
            ],
          )
        else if (_devices.where((d) => !d.isRevoked).isEmpty)
          Text(
            'لا توجد أجهزة مربوطة.',
            style: MdType.bodyS.copyWith(color: c.textMuted),
          ),
        for (final d in _devices.where((d) => !d.isRevoked))
          Padding(
            padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
            child: MdListRow(
              title: d.deviceName ?? 'جهاز غير مسمّى',
              subtitle: d.scope == AccessScope.parent ? 'ولي الأمر' : 'الطالب',
              trailing: IconButton(
                key: Key('revoke:${d.id}'),
                tooltip: 'إلغاء الربط',
                icon: const Icon(Icons.link_off),
                onPressed: () => _revoke(d),
              ),
            ),
          ),
      ],
    );
  }
}
