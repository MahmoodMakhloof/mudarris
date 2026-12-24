import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/permission_gate.dart';
import '../../core/day_label.dart';
import '../../core/egypt_defaults.dart';
import '../../core/tenant_clock.dart';
import '../../core/time_label.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/profile_repository.dart' show ProfileAccess;
import '../../data/repos/registrations_repository.dart';
import '../../data/repos/students_repository.dart';
import '../groups/group_labels.dart';
import '../money/money_support.dart' show showMoneyConfirm;
import '../money/receipt_share.dart';
import '../whatsapp/send_sheet.dart';
import '../whatsapp/templates_repository.dart';
import '../whatsapp/whatsapp_routes.dart';

/// Newest first (the repository's order); with a search, the rows whose name,
/// area, grade or phones match.
List<PendingRegistrationRow> visibleRegistrations(
  List<PendingRegistrationRow> all,
  String query,
) {
  final q = normalizeArabic(query);
  if (q.isEmpty) return all;
  final digits = normalizeDigits(query).replaceAll(RegExp('[^0-9]'), '');
  return [
    for (final r in all)
      if (normalizeArabic(r.name).contains(q) ||
          normalizeArabic(r.areaName).contains(q) ||
          normalizeArabic(EgyptDefaults.gradeSpoken(r.gradeYear)).contains(q) ||
          (digits.length >= 3 &&
              ('${r.phone ?? ''} ${r.parentPhone}').contains(digits)))
        r,
  ];
}

/// `الثلاثاء 1 ديسمبر، 2:30 م` in the tenant's [timezone] (default: Egypt), never
/// the device's zone.
String submittedAtLabel(
  String iso, {
  String timezone = EgyptDefaults.timezone,
}) {
  final instant = DateTime.tryParse(iso);
  if (instant == null) return '';
  final t = tenantWallClock(timezone, instant);
  String two(int n) => n.toString().padLeft(2, '0');
  final day = dayLabelAr('${t.year}-${two(t.month)}-${two(t.day)}');
  return '$day، ${timeLabelAr('${two(t.hour)}:${two(t.minute)}')}';
}

/// The public sign-ups waiting for the teacher: search, write to the family or call it, convert to a student
/// (the student form, prefilled), reject one or many. Needs `view_students`;
/// acting needs `edit_students`, and writing `send_whatsapp` (all fail closed).
class RegistrationsPage extends StatefulWidget {
  const RegistrationsPage({
    super.key,
    required this.registrations,
    required this.onConvert,
    this.profile,
    this.groups,
    this.students,
    this.templates,
    this.launch,
  });

  /// The tenant profile, for its timezone (the Egyptian default without it) and the reasons for an exemption.
  final ProfileAccess? profile;

  /// The group each one asked for, and how many are in it; null leaves it out.
  final GroupsAccess? groups;
  final StudentsAccess? students;

  /// Remembers who was written to; null leaves it out.
  final TemplatesAccess? templates;

  /// Opens WhatsApp or the dialler; tests replace it.
  final LinkLauncher? launch;

  final RegistrationsAccess registrations;

  /// Opens the convert form for a registration id.
  final void Function(String id) onConvert;

  @override
  State<RegistrationsPage> createState() => _RegistrationsPageState();
}

class _RegistrationsPageState extends State<RegistrationsPage> {
  String _query = '';
  bool _selecting = false;
  final _selected = <String>{};
  late final Stream<List<PendingRegistrationRow>> _stream = widget.registrations
      .watch();
  String _zone = EgyptDefaults.timezone;

  /// The label of each reason for an exemption, by its key.
  Map<String, String> _reasons = const {};
  Map<String, GroupRow> _groups = const {};
  Map<String, int> _counts = const {};
  Set<String> _written = const {};
  final _subs = <StreamSubscription<Object?>>[];

  /// The device's record of who was answered (see [TemplatesAccess.sentIn]).
  static const _round = 'registrations';

  @override
  void initState() {
    super.initState();
    unawaited(_loadProfile());
    unawaited(_loadWritten());
    if (widget.groups?.watchAll() case final groups?) {
      _subs.add(
        groups.listen(
          (l) => setState(
            () => _groups = {
              for (final g in l)
                if (g.group.status == GroupStatus.active) g.group.id: g.group,
            },
          ),
          onError: (_) {},
        ),
      );
    }
    if (widget.students?.watchCounts() case final counts?) {
      _subs.add(
        counts.listen((m) => setState(() => _counts = m), onError: (_) {}),
      );
    }
  }

  @override
  void dispose() {
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    super.dispose();
  }

  Future<void> _loadProfile() async {
    try {
      final row = await widget.profile?.watch().first;
      if (row == null || !mounted) return;
      setState(() {
        _zone = row.timezone;
        _reasons = {
          for (final r in row.billing.exemptionReasons) r.key: r.label,
        };
      });
    } on Object {
      // The Egyptian default stays.
    }
  }

  Future<void> _loadWritten() async {
    try {
      final sent = await widget.templates?.sentIn(_round);
      if (sent != null && mounted) setState(() => _written = sent.ids);
    } on Object {
      // Nobody is marked as answered.
    }
  }

  Future<void> _message(PendingRegistrationRow r) async {
    final sent = await showSendSheet(
      context,
      canSend: true,
      student: applicant(r),
      send: const SendContext(kind: TemplateKind.registration),
      launch: widget.launch,
    );
    if (!sent || !mounted) return;
    setState(() => _written = {..._written, r.id});
    await widget.templates?.markSent(_round, r.id);
  }

  Future<void> _call(PendingRegistrationRow r) async {
    try {
      await (widget.launch ?? launchExternal)(
        Uri(scheme: 'tel', path: r.parentPhone),
      );
    } on Object {
      // No phone on a tablet: the number is on the card.
    }
  }

  void _toast(String text) => ScaffoldMessenger.maybeOf(
    context,
  )?.showSnackBar(SnackBar(content: Text(text)));

  void _exitSelection() => setState(() {
    _selecting = false;
    _selected.clear();
  });

  Future<void> _reject(PendingRegistrationRow r) async {
    final sure = await showMoneyConfirm(
      context,
      title: 'رفض طلب التسجيل؟',
      body: 'هيتشال طلب ${r.name} من القايمة.',
      confirmLabel: 'رفض',
      danger: true,
    );
    if (!sure || !mounted) return;
    try {
      await widget.registrations.dismiss(r.id);
      _toast('اتسجل طلب الرفض');
    } on RegistrationGone {
      // Already gone (converted or dismissed elsewhere): nothing to do.
    } on Object {
      _toast('العملية متمتش. جرّب تاني.');
    }
  }

  Future<void> _rejectSelected() async {
    final ids = _selected.toList();
    if (ids.isEmpty) return;
    final sure = await showMoneyConfirm(
      context,
      title: 'رفض الطلبات المختارة؟',
      body: 'هيتشال ${ids.length} طلب من القايمة.',
      confirmLabel: 'رفض الكل',
      danger: true,
    );
    if (!sure || !mounted) return;
    var failed = 0;
    for (final id in ids) {
      try {
        await widget.registrations.dismiss(id);
      } on RegistrationGone {
        // Already gone.
      } on Object {
        failed++;
      }
    }
    if (!mounted) return;
    _exitSelection();
    _toast(
      failed == 0
          ? 'اتسجل رفض ${ids.length} طلب'
          : '$failed طلب متلغوش. جرّب تاني.',
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!context.can(kViewStudents)) {
      return const Center(
        child: MdEmptyState(
          title: 'مش متاح ليك',
          body: 'معندكش صلاحية تشوف طلبات التسجيل.',
        ),
      );
    }
    final canEdit = context.can(kEditStudents);
    return StreamBuilder<List<PendingRegistrationRow>>(
      stream: _stream,
      builder: (context, snap) {
        if (snap.hasError) {
          return const Center(
            child: MdEmptyState(
              key: Key('registrationsError'),
              title: 'مقدرناش نحمّل الطلبات',
              body: 'جرّب تاني بعد شوية.',
            ),
          );
        }
        final all = snap.data;
        if (all == null) {
          return const Center(child: CircularProgressIndicator());
        }
        if (all.isEmpty) {
          return const Center(
            child: MdEmptyState(
              key: Key('noRegistrations'),
              title: 'مفيش طلبات تسجيل',
              body: 'الطلبات اللي بتيجي من صفحة التسجيل العامة هتظهر هنا.',
            ),
          );
        }
        final live = {for (final r in all) r.id};
        _selected.retainWhere(live.contains);
        final shown = visibleRegistrations(all, _query);
        return Column(
          children: [
            _header(canEdit, shown),
            Expanded(
              child: shown.isEmpty
                  ? const Center(
                      child: MdEmptyState(
                        key: Key('noMatches'),
                        title: 'مفيش نتايج',
                        body: 'جرّب كلمة تانية.',
                      ),
                    )
                  : ListView(
                      padding: const EdgeInsetsDirectional.all(MdSpace.s4),
                      children: [
                        for (final r in shown)
                          Padding(
                            padding: const EdgeInsetsDirectional.only(
                              bottom: MdSpace.s3,
                            ),
                            child: _card(r, canEdit),
                          ),
                      ],
                    ),
            ),
          ],
        );
      },
    );
  }

  Widget _header(bool canEdit, List<PendingRegistrationRow> shown) => MdBand(
    section: MdSection.people,
    padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 8, 16),
    child: _selecting ? _picking(shown) : _searching(canEdit),
  );

  Widget _picking(List<PendingRegistrationRow> shown) {
    final allShown =
        shown.isNotEmpty && shown.every((r) => _selected.contains(r.id));
    return Row(
      children: [
        Expanded(
          child: Text(
            'اخترت ${_selected.length}',
            style: MdType.titleL.copyWith(color: MdSection.people.on),
          ),
        ),
        IconButton(
          key: const Key('selectAll'),
          tooltip: allShown ? 'إلغاء تحديد الكل' : 'تحديد الكل',
          icon: Icon(allShown ? Icons.deselect : Icons.select_all),
          onPressed: shown.isEmpty
              ? null
              : () => setState(() {
                  final ids = shown.map((r) => r.id);
                  allShown ? _selected.removeAll(ids) : _selected.addAll(ids);
                }),
        ),
        IconButton(
          key: const Key('deleteSelected'),
          tooltip: 'رفض المختار',
          icon: const Icon(Icons.delete_sweep_outlined),
          onPressed: _selected.isEmpty ? null : _rejectSelected,
        ),
        IconButton(
          key: const Key('cancelSelect'),
          tooltip: 'إلغاء',
          icon: const Icon(Icons.close),
          onPressed: _exitSelection,
        ),
      ],
    );
  }

  Widget _searching(bool canEdit) => Row(
    crossAxisAlignment: CrossAxisAlignment.end,
    children: [
      Expanded(
        child: MdSearchField(
          key: const Key('search'),
          hint: 'الاسم أو الموبايل أو المنطقة',
          onChanged: (v) => setState(() => _query = v),
        ),
      ),
      if (canEdit)
        IconButton(
          key: const Key('selectMode'),
          tooltip: 'اختيار أكتر من طلب',
          icon: const Icon(Icons.checklist),
          onPressed: () => setState(() => _selecting = true),
        ),
    ],
  );

  Widget _card(PendingRegistrationRow r, bool canEdit) {
    final c = MdColors.of(context);
    final muted = MdType.bodyS.copyWith(color: c.textMuted);
    final picked = _selected.contains(r.id);
    final group = _groups[r.groupId];
    final acting = canEdit && !_selecting;
    final canWrite = context.can(kWhatsAppPermission);
    return InkWell(
      key: Key('reg:${r.id}'),
      borderRadius: BorderRadius.circular(MdRadius.paper),
      onTap: _selecting
          ? () => setState(
              () => picked ? _selected.remove(r.id) : _selected.add(r.id),
            )
          : null,
      child: MdCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (_selecting)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: MdSpace.s2),
                    child: Icon(
                      picked ? Icons.check_circle : Icons.circle_outlined,
                      color: picked ? c.primary : c.textMuted,
                    ),
                  ),
                Expanded(
                  child: Text(
                    r.name,
                    style: MdType.titleM.copyWith(color: c.text),
                  ),
                ),
                MdPill(
                  label: EgyptDefaults.gradeSpoken(r.gradeYear),
                  tone: MdPillTone.neutral,
                ),
                if (acting)
                  IconButton(
                    key: Key('reject:${r.id}'),
                    tooltip: 'رفض',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => _reject(r),
                  ),
              ],
            ),
            Text(
              '${r.areaName}، اتبعت ${submittedAtLabel(r.submittedAt, timezone: _zone)}',
              style: muted,
            ),
            if (group != null) ...[
              const SizedBox(height: MdSpace.s3),
              _wish(group),
            ],
            const SizedBox(height: MdSpace.s3),
            Text('ولي الأمر: ${r.parentPhone}', style: muted),
            if (r.phone != null) Text('الطالب: ${r.phone}', style: muted),
            if (r.guardianName != null)
              Text('ولي الأمر وافق: ${r.guardianName}', style: muted),
            if (r.exemptionReason case final reason?)
              Text(
                'طلب إعفاء: ${_reasons[reason] ?? reason}',
                style: MdType.bodyStrong.copyWith(color: c.text),
              ),
            if (_written.contains(r.id))
              Row(
                key: Key('written:${r.id}'),
                spacing: MdSpace.s1,
                children: [
                  Icon(Icons.check_rounded, size: 18, color: c.primary),
                  Text(
                    'اتبعتله رسالة',
                    style: MdType.bodyS.copyWith(color: c.primary),
                  ),
                ],
              ),
            if (!_selecting) ...[
              const SizedBox(height: MdSpace.s4),
              Row(
                spacing: MdSpace.s2,
                children: [
                  if (canEdit)
                    Expanded(
                      flex: 5,
                      child: MdButton(
                        key: Key('convert:${r.id}'),
                        label: 'إضافة كطالب',
                        dense: true,
                        expand: true,
                        onPressed: () => widget.onConvert(r.id),
                      ),
                    ),
                  if (canWrite)
                    Expanded(
                      flex: 4,
                      child: MdButton(
                        key: Key('message:${r.id}'),
                        label: 'رسالة',
                        icon: Icons.chat_outlined,
                        kind: MdButtonKind.secondary,
                        dense: true,
                        expand: true,
                        onPressed: () => _message(r),
                      ),
                    ),
                  Expanded(
                    flex: 4,
                    child: MdButton(
                      key: Key('call:${r.id}'),
                      label: 'اتصال',
                      icon: Icons.call_outlined,
                      kind: MdButtonKind.ghost,
                      dense: true,
                      expand: true,
                      onPressed: () => _call(r),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// The group asked for, with its times: what is agreed on in the call.
  Widget _wish(GroupRow g) {
    final c = MdColors.of(context);
    return Row(
      children: [
        MdIconTile(
          Icons.schedule_rounded,
          color: groupAccent(g.color, g.id).color,
          size: 40,
        ),
        const SizedBox(width: MdSpace.s3),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'عايز ${g.name}',
                style: MdType.bodyStrong.copyWith(color: c.text),
              ),
              if (g.schedule.isNotEmpty)
                Text(
                  scheduleSummary(g.schedule),
                  style: MdType.bodyS.copyWith(color: c.textMuted),
                ),
            ],
          ),
        ),
        if (isFull(_counts[g.id] ?? 0, g.maxStudents))
          const MdPill(label: 'مكتملة', tone: MdPillTone.caution),
      ],
    );
  }
}
