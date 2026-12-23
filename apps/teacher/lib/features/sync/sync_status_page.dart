import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../core/md_confirm.dart';
import '../../data/sync/command_specs.dart';
import '../../data/sync/outbox.dart';
import '../../data/sync/sync_engine.dart';
import '../subscription/upgrade_sheet.dart';
import 'sync_controls.dart';

/// The Arabic message of a rejection [code]. Unknown codes (the set is open) fall
/// back to a generic line that still carries the code, so support can read it.
/// Whether [code] has its own message in the fixed table.
bool isKnownRejectionCode(String? code) => _messages.containsKey(code);

String rejectionMessageAr(String? code) {
  if (code == null || code.isEmpty) return 'تعذّر تنفيذ العملية';
  return _messages[code] ?? 'تعذّر تنفيذ العملية ($code)';
}

const Map<String, String> _messages = {
  'forbidden': 'ليس لديك صلاحية لهذه العملية',
  'not_found': 'العنصر غير موجود أو تم حذفه',
  'entity_deleted': 'تم حذف هذا العنصر',
  'validation_failed': 'بيانات غير صالحة',
  'already_exists': 'موجود بالفعل',
  'invalid_transition': 'لا يمكن تغيير الحالة بهذا الشكل',
  'invoice_has_payments': 'لا يمكن إلغاء فاتورة عليها مدفوعات',
  'insufficient_credit': 'الرصيد غير كافٍ',
  'exceeds_remaining': 'المبلغ أكبر من المتبقي',
  'net_would_be_negative': 'الصافي سيصبح بالسالب',
  'adjustment_not_open': 'تم البت في هذا التعديل بالفعل',
  'conflict_not_open': 'تم حل هذا التعارض بالفعل',
  'not_billable': 'لا يوجد ما يُحاسب عليه لهذا الشهر',
  'plan_limit_reached': 'وصلت للحد الأقصى في باقتك',
  'subscription_suspended': 'الاشتراك متوقف مؤقتًا',
};

/// Sync status: what is waiting, what was refused, what is parked and why nothing
/// is moving. Quarantined commands, `payment.record` first, each with a retry.
class SyncStatusPage extends StatefulWidget {
  const SyncStatusPage({super.key, required this.controls});

  final SyncControls controls;

  @override
  State<SyncStatusPage> createState() => _SyncStatusPageState();
}

class _SyncStatusPageState extends State<SyncStatusPage> {
  SyncSnapshot? _snap;
  StreamSubscription<SyncStatus>? _sub;
  bool _syncing = false;
  final _busy = <String>{};

  @override
  void initState() {
    super.initState();
    _sub = widget.controls.watch().listen((_) => _reload());
    _reload();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _reload() async {
    try {
      final s = await widget.controls.snapshot();
      if (mounted) setState(() => _snap = s);
    } on Object {
      // The database may be closing (sign-out); keep what is on screen.
    }
  }

  Future<void> _syncNow() async {
    setState(() => _syncing = true);
    try {
      await widget.controls.syncNow();
      await _reload();
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _guarded(String id, Future<void> Function() action) async {
    if (!_busy.add(id)) return;
    setState(() {});
    try {
      await action();
      await _reload();
    } finally {
      _busy.remove(id);
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final snap = _snap;
    return Scaffold(
      appBar: const MdAppBar(title: 'حالة المزامنة'),
      body: snap == null
          ? const Center(child: CircularProgressIndicator())
          : _body(context, snap),
    );
  }

  Widget _body(BuildContext context, SyncSnapshot snap) {
    final st = snap.status;
    final quiet =
        st.pending == 0 &&
        snap.log.isEmpty &&
        !st.blockedPermanent &&
        !st.updateRequired &&
        st.pullError == null &&
        st.stuckPhotos == 0;
    // Money first, whatever order the controls handed over.
    final parked = [
      ...snap.quarantined.where((q) => q.type == kNeverExpireType),
      ...snap.quarantined.where((q) => q.type != kNeverExpireType),
    ];

    return ListView(
      padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s6),
      children: [
        MdBand(
          section: MdSection.info,
          child: Builder(
            builder: (context) {
              final on = MdColors.of(context).text;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    quiet
                        ? 'كل شيء مُرسل ومحدّث'
                        : st.pending > 0
                        ? 'بانتظار الإرسال: ${st.pending}'
                        : 'لا توجد عمليات بانتظار الإرسال',
                    style: MdType.headline.copyWith(color: on),
                  ),
                  const SizedBox(height: MdSpace.s1),
                  Text(
                    snap.lastPullAt == null
                        ? 'لم يتم تحديث البيانات بعد'
                        : StaleBanner.ageLabel(
                            snap.lastPullAt!,
                            DateTime.now(),
                          ),
                    style: MdType.body.copyWith(color: on),
                  ),
                  const SizedBox(height: MdSpace.s4),
                  MdButton(
                    label: 'مزامنة الآن',
                    icon: Icons.sync,
                    loading: _syncing,
                    expand: true,
                    onPressed: _syncing ? null : _syncNow,
                  ),
                ],
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (st.updateRequired)
                const _Notice(
                  'يلزم تحديث التطبيق لمتابعة المزامنة. حدّث مدرِس من المتجر.',
                  tone: _Tone.warn,
                ),
              if (st.blockedPermanent)
                _Notice(
                  'المزامنة متوقفة لأن الخادم يرفض الإرسال (رمز ${st.blockedCode ?? '-'}). '
                  'بياناتك محفوظة على الجهاز. تواصل مع الدعم.',
                  tone: _Tone.warn,
                ),
              if (st.pullError != null)
                const _Notice(
                  'تعذّر تحديث البيانات من الخادم. سنحاول مرة أخرى تلقائيًا.',
                  tone: _Tone.warn,
                ),
              if (st.stuckPhotos > 0)
                _Notice('عمليات بانتظار رفع الصور: ${st.stuckPhotos}'),
        if (parked.isNotEmpty) ...[
          const _Heading('عمليات متوقفة تحتاج إلى انتباه'),
          for (final q in parked) _quarantinedRow(context, q),
        ],
        if (snap.log.isNotEmpty) ...[
          const _Heading('عمليات لم تُنفَّذ'),
          for (final l in snap.log) _logRow(context, l),
        ],
        if (snap.pending.isNotEmpty) ...[
          const _Heading('بانتظار الإرسال'),
          for (final p in snap.pending) _pendingRow(context, p),
        ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _quarantinedRow(BuildContext context, QueuedCommand q) {
    final c = MdColors.of(context);
    final money = q.type == kNeverExpireType;
    final row = MdCard(
      key: Key('quarantine-${q.commandId}'),
      padding: const EdgeInsetsDirectional.all(MdSpace.s3),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  commandLabelAr(q.type),
                  style: (money ? MdType.bodyStrong : MdType.body).copyWith(
                    color: c.text,
                  ),
                ),
                if (money) ...[
                  const SizedBox(height: MdSpace.s1),
                  const MdPill(label: 'دفعة مالية', tone: MdPillTone.caution),
                ],
                if (q.detail != null) ...[
                  const SizedBox(height: MdSpace.s1),
                  Text(
                    q.detail!,
                    key: Key('detail-${q.commandId}'),
                    style: MdType.bodyS.copyWith(color: c.text),
                  ),
                ],
                if (q.lastError != null) ...[
                  const SizedBox(height: MdSpace.s1),
                  Text(
                    // The stored error may be a transport message: only known
                    // codes are translated, never raw text.
                    isKnownRejectionCode(q.lastError)
                        ? rejectionMessageAr(q.lastError)
                        : 'تعذّر إرسال هذه العملية. حاول مرة أخرى.',
                    style: MdType.caption.copyWith(color: c.textMuted),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: MdSpace.s3),
          MdButton(
            label: 'إعادة المحاولة',
            dense: true,
            loading: _busy.contains(q.commandId),
            onPressed: _busy.contains(q.commandId)
                ? null
                : () => _guarded(
                    q.commandId,
                    () => widget.controls.retryQuarantined(q.commandId),
                  ),
          ),
        ],
      ),
    );
    if (!money) return Padding(padding: _rowGap, child: row);
    return Padding(
      padding: _rowGap,
      child: DecoratedBox(
        key: Key('quarantine-highlight-${q.commandId}'),
        decoration: BoxDecoration(
          border: Border.all(color: c.primary, width: 2),
          borderRadius: BorderRadius.circular(MdRadius.paper),
        ),
        child: row,
      ),
    );
  }

  Widget _logRow(BuildContext context, CommandLogEntry l) {
    final c = MdColors.of(context);
    return Padding(
      padding: _rowGap,
      child: MdCard(
        padding: const EdgeInsetsDirectional.all(MdSpace.s3),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    commandLabelAr(l.type),
                    style: MdType.body.copyWith(color: c.text),
                  ),
                  if (l.detail != null) ...[
                    const SizedBox(height: MdSpace.s1),
                    Text(
                      l.detail!,
                      key: Key('detail-${l.commandId}'),
                      style: MdType.bodyStrong.copyWith(color: c.text),
                    ),
                  ],
                  const SizedBox(height: MdSpace.s1),
                  Text(
                    l.isExpired
                        ? 'انتهت مهلة هذه العملية قبل إرسالها'
                        : rejectionMessageAr(l.code),
                    style: MdType.caption.copyWith(color: c.warn),
                  ),
                ],
              ),
            ),
            const SizedBox(width: MdSpace.s3),
            if (PlanLimitInfo.fromRejection(l.code, l.details)
                case final limit?) ...[
              MdButton(
                key: Key('limit-${l.commandId}'),
                label: 'التفاصيل',
                kind: MdButtonKind.ghost,
                dense: true,
                onPressed: () => UpgradeSheet.show(context, limit),
              ),
              const SizedBox(width: MdSpace.s2),
            ],
            MdButton(
              label: 'تم',
              kind: MdButtonKind.ghost,
              dense: true,
              loading: _busy.contains(l.commandId),
              onPressed: _busy.contains(l.commandId)
                  ? null
                  : () async {
                      if (!await _confirmDismiss(l)) return;
                      await _guarded(
                        l.commandId,
                        () => widget.controls.acknowledge(l.commandId),
                      );
                    },
            ),
          ],
        ),
      ),
    );
  }

  /// A refused payment is cash the teacher took: dismissing it asks once more and
  /// repeats the details (A-I3). Everything else is dismissed at once.
  Future<bool> _confirmDismiss(CommandLogEntry l) async {
    if (l.type == kNeverExpireType) {
      final sure = await showMdConfirm(
        context,
        title: 'دفعة لم تُسجَّل',
        body:
            '${l.detail ?? commandLabelAr(l.type)}\n'
            'الدفعة دي ما اتسجّلتش على السيرفر. اتأكد إنك سجّلتها تاني أو '
            'رجّعت المبلغ للطالب قبل ما تخفي الرسالة.',
        confirmLabel: 'تم، اخفِ الرسالة',
        cancelLabel: 'رجوع',
        cancelKey: const Key('keepRejected'),
        confirmKey: const Key('dismissRejected'),
      );
      return sure == true && mounted;
    }
    return true;
  }

  Widget _pendingRow(BuildContext context, QueuedCommand p) {
    final c = MdColors.of(context);
    final old =
        p.type == kNeverExpireType &&
        DateTime.now().difference(p.createdAt) > kCommandExpiry;
    return Padding(
      padding: _rowGap,
      child: MdCard(
        padding: const EdgeInsetsDirectional.all(MdSpace.s3),
        child: Row(
          children: [
            Expanded(
              child: Text(
                commandLabelAr(p.type),
                style: MdType.body.copyWith(color: c.text),
              ),
            ),
            if (old) const MdPill(label: 'قديمة', tone: MdPillTone.warn),
          ],
        ),
      ),
    );
  }
}

const _rowGap = EdgeInsetsDirectional.only(top: MdSpace.s2);

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.only(
      top: MdSpace.s6,
      bottom: MdSpace.s1,
    ),
    child: Text(
      text,
      style: MdType.titleM.copyWith(color: MdColors.of(context).text),
    ),
  );
}

enum _Tone { info, warn }

class _Notice extends StatelessWidget {
  const _Notice(this.text, {this.tone = _Tone.info});

  final String text;
  final _Tone tone;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final warn = tone == _Tone.warn;
    return Padding(
      padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s3),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: warn ? c.warnSoft : c.surfaceRaised,
          borderRadius: BorderRadius.circular(MdRadius.md),
          border: Border.all(color: warn ? c.warn : c.hairline),
        ),
        child: Padding(
          padding: const EdgeInsetsDirectional.all(MdSpace.s3),
          child: Text(text, style: MdType.bodyS.copyWith(color: c.text)),
        ),
      ),
    );
  }
}
