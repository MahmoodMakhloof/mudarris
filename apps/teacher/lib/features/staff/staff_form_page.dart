import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../core/md_confirm.dart';
import '../../data/repos/staff_repository.dart';
import '../auth/auth_cubit.dart';
import '../money/receipt_share.dart' show LinkLauncher;
import '../settings/settings_widgets.dart';
import '../subscription/upgrade_sheet.dart';
import 'initial_password_sheet.dart';
import 'staff_errors.dart';
import 'staff_presets.dart';
import 'staff_routes.dart';

final _emailRe = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

/// Add a staff member (`memberId` null) or edit one's role and permissions. Online only;
/// needs `manage_employees`. Ticks the caller does not hold are never offered (the server
/// refuses a grant beyond the caller's own access).
class StaffFormPage extends StatelessWidget {
  const StaffFormPage({
    super.key,
    required this.staff,
    this.memberId,
    this.onActivity,
    this.launch,
  });

  final StaffAccess staff;
  final String? memberId;

  /// Opens the log of what this member did.
  final VoidCallback? onActivity;

  /// Opens WhatsApp for the password share; the platform launcher when null.
  final LinkLauncher? launch;

  @override
  Widget build(BuildContext context) => PermissionGate(
    perm: kStaffPermission,
    child: _FormBody(
      staff: staff,
      memberId: memberId,
      onActivity: onActivity,
      launch: launch,
    ),
  );
}

class _FormBody extends StatefulWidget {
  const _FormBody({
    required this.staff,
    this.memberId,
    this.onActivity,
    this.launch,
  });

  final StaffAccess staff;
  final String? memberId;
  final VoidCallback? onActivity;
  final LinkLauncher? launch;

  @override
  State<_FormBody> createState() => _FormBodyState();
}

class _FormBodyState extends State<_FormBody> {
  final _email = TextEditingController();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  String _role = 'assistant';
  Set<String> _selected = {};
  bool _showErrors = false;
  bool _more = false;
  bool _busy = false;
  bool _done = false;
  bool _loading = false;
  String? _error;
  bool _exists = false;
  String? _loadError;
  bool _refused = false;
  StaffMember? _member;

  bool get _editing => widget.memberId != null;

  PermissionSet get _mine =>
      PermissionSet.fromClaims(claimsOf(context.read<AuthCubit>().state)!);

  bool _offered(String p) => _mine.has(p);

  Set<String> _presetFor(String role) => {
    for (final p in kRolePresets[role] ?? const <String>[])
      if (_offered(p)) p,
  };

  @override
  void initState() {
    super.initState();
    if (_editing) {
      _loading = true;
      _loadMember();
    } else {
      _selected = _presetFor(_role);
    }
  }

  @override
  void dispose() {
    _email.dispose();
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _loadMember() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final all = await widget.staff.list();
      if (!mounted) return;
      final m = all.where((x) => x.id == widget.memberId).firstOrNull;
      final me = claimsOf(context.read<AuthCubit>().state)?.userId;
      setState(() {
        _loading = false;
        if (m == null) {
          _loadError = 'المساعد ده مش موجود.';
        } else if (m.role == 'owner' ||
            m.id == me ||
            !kStaffRoles.contains(m.role)) {
          // The server refuses both; never offer it (a deep link lands here too).
          _refused = true;
        } else {
          _member = m;
          _role = m.role;
          _selected = m.permissions.toSet();
        }
      });
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadError = staffErrorAr(e);
        });
      }
    }
  }

  Future<void> _pickRole(String role) async {
    if (role == _role) return;
    final customised = !_sameSet(
      _selected.where(_offered).toSet(),
      _presetFor(_role),
    );
    var replace = true;
    if (customised) {
      final choice = await showDialog<bool>(
        context: context,
        barrierColor: MdColors.of(context).scrim,
        builder: (dialogContext) => Dialog(
          backgroundColor: Colors.transparent,
          child: MdDialog(
            title: 'تغيير الدور',
            body:
                'عدّلت الصلاحيات بإيدك. تحب نستبدلها بصلاحيات الدور الجديد ولا نسيبها؟',
            actions: [
              MdButton(
                key: const Key('keepPerms'),
                label: 'نسيبها',
                kind: MdButtonKind.ghost,
                onPressed: () => Navigator.of(dialogContext).pop(false),
              ),
              MdButton(
                key: const Key('usePreset'),
                label: 'نستبدلها',
                onPressed: () => Navigator.of(dialogContext).pop(true),
              ),
            ],
          ),
        ),
      );
      if (choice == null || !mounted) return;
      replace = choice;
    }
    setState(() {
      _role = role;
      if (replace) {
        // Ticks the caller cannot see (editing) stay as they are.
        _selected = {
          ..._selected.where((p) => !_offered(p)),
          ..._presetFor(role),
        };
      }
    });
  }

  static bool _sameSet(Set<String> a, Set<String> b) =>
      a.length == b.length && a.containsAll(b);

  String? get _emailError {
    if (!_showErrors) return null;
    return _emailRe.hasMatch(_email.text.trim())
        ? null
        : 'الإيميل ده مش مظبوط.';
  }

  String? get _nameError {
    if (!_showErrors) return null;
    final n = _name.text.trim();
    return n.isEmpty || n.length > 200 ? 'اكتب الاسم.' : null;
  }

  String? get _phoneError {
    if (!_showErrors || _phone.text.trim().isEmpty) return null;
    return isValidPhoneInput(_phone.text) ? null : 'رقم الموبايل مش صح.';
  }

  List<String> get _ticks => [
    for (final p in kAllPermissions)
      if (_selected.contains(p)) p,
  ];

  Future<void> _save() async {
    if (_busy || _done) return;
    if (!_editing) {
      setState(() => _showErrors = true);
      if (_emailError != null || _nameError != null || _phoneError != null) {
        return;
      }
    }
    setState(() {
      _busy = true;
      _error = null;
      _exists = false;
    });
    try {
      if (_editing) {
        await widget.staff.update(
          widget.memberId!,
          role: _role,
          permissions: _ticks,
        );
        _done = true;
        if (mounted) _leave();
        return;
      }
      final created = await widget.staff.create(
        email: _email.text.trim().toLowerCase(),
        displayName: _name.text.trim(),
        role: _role,
        permissions: _ticks,
      );
      _done = true;
      if (!mounted) return;
      // The password is shown over the form: the button must not keep spinning behind it.
      setState(() => _busy = false);
      // The password is handed to the sheet and to nothing else; it is not kept here.
      await showInitialPasswordSheet(
        context,
        email: created.email,
        password: created.initialPassword,
        phone: _phone.text,
        launch: widget.launch,
      );
      if (mounted) _leave();
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _error = staffErrorAr(e);
          _exists = !_editing && staffCreateConflict(e);
        });
        // A full plan or a suspended subscription: explain and offer the upgrade.
        // Nothing is queued here (staff calls are online), so nothing is dropped.
        final limit = PlanLimitInfo.fromException(e);
        if (limit != null) unawaited(UpgradeSheet.show(context, limit));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// He forgot his password: a new temporary one, handed over as the first was.
  Future<void> _newPassword() async {
    if (_busy) return;
    final yes = await showMdConfirm(
      context,
      title: 'كلمة سر جديدة',
      body:
          'كلمة السر القديمة هتبطل، وأي موبايل داخل بحساب «${_member!.displayName}» هيخرج منه.',
      confirmLabel: 'اعملها',
      confirmKey: const Key('newPasswordConfirm'),
    );
    if (yes != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final made = await widget.staff.newPassword(widget.memberId!);
      if (!mounted) return;
      setState(() => _busy = false);
      await showInitialPasswordSheet(
        context,
        email: made.email,
        password: made.initialPassword,
        again: true,
        launch: widget.launch,
      );
    } on Object catch (e) {
      if (mounted) setState(() => _error = staffErrorAr(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _leave() {
    final nav = Navigator.of(context);
    if (nav.canPop()) nav.pop();
  }

  Widget _permissions(MdColors c) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        spacing: MdSpace.s2,
        children: [
          Expanded(
            child: MdButton(
              key: const Key('allPerms'),
              label: 'الكل',
              kind: MdButtonKind.ghost,
              dense: true,
              expand: true,
              onPressed: () => setState(
                () => _selected = {
                  ..._selected,
                  ...kAllPermissions.where(_offered),
                },
              ),
            ),
          ),
          Expanded(
            child: MdButton(
              key: const Key('nonePerms'),
              label: 'ولا حاجة',
              kind: MdButtonKind.ghost,
              dense: true,
              expand: true,
              onPressed: () => setState(
                () => _selected = _selected.where((p) => !_offered(p)).toSet(),
              ),
            ),
          ),
        ],
      ),
      for (final g in kPermissionGroups)
        if (g.permissions.any(_offered)) ...[
          Padding(
            padding: const EdgeInsetsDirectional.only(top: MdSpace.s3),
            child: Text(
              g.title,
              style: MdType.bodyS.copyWith(color: c.textMuted),
            ),
          ),
          for (final p in g.permissions.where(_offered))
            CheckboxListTile(
              key: Key('perm:$p'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              dense: true,
              title: Text(kPermissionLabelsAr[p]!, style: MdType.body),
              value: _selected.contains(p),
              onChanged: (v) => setState(() {
                if (v ?? false) {
                  _selected = {..._selected, p};
                } else {
                  _selected = {..._selected}..remove(p);
                }
              }),
            ),
        ],
    ],
  );

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_loadError != null) {
      return Center(
        child: MdEmptyState(
          title: _loadError!,
          action: _loadError == kStaffOfflineAr
              ? MdButton(
                  key: const Key('retry'),
                  label: 'جرّب تاني',
                  onPressed: _loadMember,
                )
              : null,
        ),
      );
    }
    if (_refused) {
      return const Center(child: MdEmptyState(title: 'الحساب ده مبيتعدّلش.'));
    }
    return ListView(
      padding: const EdgeInsetsDirectional.all(MdSpace.s4),
      children: [
        if (_editing)
          MdListGroup(
            children: [
              MdListRow(title: _member!.displayName, subtitle: _member!.email),
              if (widget.onActivity != null)
                MdListRow(
                  key: const Key('memberActivity'),
                  title: 'عمل إيه؟',
                  subtitle: 'الدفعات اللي اتلغت والأسعار اللي اتغيّرت بحسابه',
                  trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                  onTap: widget.onActivity,
                ),
              // Nobody signs in with a disabled account.
              if (_member!.status == 'active')
                MdListRow(
                  key: const Key('newPassword'),
                  title: 'نسي كلمة السر؟',
                  subtitle: 'اعمله واحدة جديدة وابعتهاله',
                  trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                  onTap: _busy ? null : _newPassword,
                ),
            ],
          )
        else ...[
          MdTextField(
            key: const Key('name'),
            label: 'اسمه',
            controller: _name,
            error: _nameError,
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: MdSpace.s3),
          MdTextField(
            key: const Key('email'),
            label: 'الإيميل (هيدخل بيه)',
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            textDirection: TextDirection.ltr,
            error: _emailError,
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: MdSpace.s3),
          MdTextField(
            key: const Key('phone'),
            label: 'موبايله (اختياري)',
            controller: _phone,
            keyboardType: TextInputType.phone,
            textDirection: TextDirection.ltr,
            error: _phoneError,
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 6),
          Text(
            'عشان تبعتله كلمة السر على واتساب. الرقم مش بيتحفظ.',
            style: MdType.bodyS.copyWith(color: c.textMuted),
          ),
        ],
        const SizedBox(height: MdSpace.s4),
        const SectionTitle('هيعمل إيه؟'),
        const SizedBox(height: MdSpace.s2),
        MdListGroup(
          children: [
            for (final r in const ['assistant', 'cashier', 'supervisor'])
              MdListRow(
                key: Key('role:$r'),
                title: roleLabelAr(r),
                subtitle: roleNoteAr(r),
                subtitleLines: 4, // What he may not do comes last.
                trailing: Icon(
                  r == _role
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_off_rounded,
                  color: r == _role ? c.primary : c.textMuted,
                ),
                onTap: _busy ? null : () => _pickRole(r),
              ),
          ],
        ),
        const SizedBox(height: MdSpace.s3),
        FormMore(
          open: _more,
          onToggle: () => setState(() => _more = !_more),
          label: 'الصلاحيات بالتفصيل',
          note:
              '${_selected.where(_offered).length} من ${kAllPermissions.where(_offered).length}',
          children: [_permissions(c)],
        ),
        if (_error != null) ...[
          const SizedBox(height: MdSpace.s3),
          Text(_error!, style: MdType.bodyS.copyWith(color: c.warn)),
          if (_exists) ...[
            const SizedBox(height: MdSpace.s2),
            Text(
              kStaffExistsHintAr,
              key: const Key('existsHint'),
              style: MdType.bodyS.copyWith(color: c.textMuted),
            ),
          ],
        ],
        const SizedBox(height: MdSpace.s4),
        MdButton(
          key: const Key('save'),
          label: _editing ? 'حفظ' : 'إضافة',
          loading: _busy,
          expand: true,
          onPressed: _busy ? null : _save,
        ),
      ],
    );
  }
}
