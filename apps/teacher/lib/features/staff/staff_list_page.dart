import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../data/repos/staff_repository.dart';
import '../auth/auth_cubit.dart';
import 'staff_errors.dart';
import 'staff_presets.dart';
import 'staff_routes.dart';

/// المزيد > الموظفون: the staff list with add, edit and disable/enable. Online only;
/// needs `manage_employees` (nothing is fetched without it).
class StaffListPage extends StatelessWidget {
  const StaffListPage({
    super.key,
    required this.staff,
    required this.onAdd,
    required this.onEdit,
  });

  final StaffAccess staff;

  /// Opens the add form; the list reloads when it returns.
  final Future<void> Function() onAdd;

  /// Opens the edit form of a member; the list reloads when it returns.
  final Future<void> Function(String id) onEdit;

  @override
  Widget build(BuildContext context) => PermissionGate(
    perm: kStaffPermission,
    child: _ListBody(staff: staff, onAdd: onAdd, onEdit: onEdit),
  );
}

class _ListBody extends StatefulWidget {
  const _ListBody({
    required this.staff,
    required this.onAdd,
    required this.onEdit,
  });

  final StaffAccess staff;
  final Future<void> Function() onAdd;
  final Future<void> Function(String id) onEdit;

  @override
  State<_ListBody> createState() => _ListBodyState();
}

class _ListBodyState extends State<_ListBody> {
  List<StaffMember> _members = const [];
  bool _loading = true;
  String? _loadError;
  String? _error;
  final _busy = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final m = await widget.staff.list();
      if (mounted) {
        setState(() {
          _members = m;
          _loading = false;
        });
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _loadError = staffErrorAr(e);
          _loading = false;
        });
      }
    }
  }

  Future<void> _open(Future<void> Function() go) async {
    await go();
    if (mounted) await _load();
  }

  /// The owner and the signed-in user cannot be edited or disabled (the server refuses).
  bool _locked(StaffMember m) =>
      m.role == 'owner' ||
      m.id == claimsOf(context.read<AuthCubit>().state)?.userId;

  Future<void> _toggle(StaffMember m) async {
    final disabling = m.status != 'disabled';
    if (disabling) {
      final ok = await showDialog<bool>(
        context: context,
        barrierColor: MdColors.of(context).scrim,
        builder: (dialogContext) => Dialog(
          backgroundColor: Colors.transparent,
          child: MdDialog(
            title: 'إيقاف ${m.displayName}؟',
            body: 'هيتسجّل خروجه من كل أجهزته ومش هيقدر يدخل لحد ما ترجّعه.',
            actions: [
              MdButton(
                key: const Key('confirmNo'),
                label: 'إلغاء',
                kind: MdButtonKind.ghost,
                onPressed: () => Navigator.of(dialogContext).pop(false),
              ),
              MdButton(
                key: const Key('confirmYes'),
                label: 'إيقاف',
                kind: MdButtonKind.danger,
                onPressed: () => Navigator.of(dialogContext).pop(true),
              ),
            ],
          ),
        ),
      );
      if (ok != true || !mounted) return;
    }
    if (!_busy.add(m.id)) return;
    setState(() => _error = null);
    try {
      final next = await widget.staff.update(
        m.id,
        status: disabling ? 'disabled' : 'active',
      );
      if (mounted) {
        setState(() {
          _members = [for (final x in _members) x.id == next.id ? next : x];
        });
      }
    } on Object catch (e) {
      if (mounted) setState(() => _error = staffErrorAr(e));
    } finally {
      _busy.remove(m.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_loadError != null) {
      return Center(
        child: MdEmptyState(
          title: _loadError!,
          body: _loadError == kStaffOfflineAr
              ? 'اتصل بالإنترنت وحاول مرة أخرى.'
              : null,
          action: MdButton(
            key: const Key('retry'),
            label: 'إعادة المحاولة',
            onPressed: _load,
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsetsDirectional.all(MdSpace.s4),
      children: [
        MdButton(
          key: const Key('add'),
          label: 'إضافة مساعد',
          expand: true,
          onPressed: () => _open(widget.onAdd),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsetsDirectional.only(top: MdSpace.s3),
            child: Text(_error!, style: MdType.bodyS.copyWith(color: c.warn)),
          ),
        const SizedBox(height: MdSpace.s3),
        for (final m in _members)
          Padding(
            padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s2),
            child: MdListRow(
              title: m.displayName,
              subtitle: m.email,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (m.status == 'disabled')
                    const MdPill(label: 'موقوف', tone: MdPillTone.warn),
                  MdPill(label: roleLabelAr(m.role)),
                  if (!_locked(m)) ...[
                    IconButton(
                      key: Key('edit:${m.id}'),
                      tooltip: 'تعديل',
                      icon: const Icon(Icons.edit_outlined),
                      onPressed: () => _open(() => widget.onEdit(m.id)),
                    ),
                    IconButton(
                      key: Key('toggle:${m.id}'),
                      tooltip: m.status == 'disabled' ? 'تفعيل' : 'إيقاف',
                      icon: Icon(
                        m.status == 'disabled'
                            ? Icons.check_circle_outline
                            : Icons.block,
                      ),
                      onPressed: () => _toggle(m),
                    ),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }
}
