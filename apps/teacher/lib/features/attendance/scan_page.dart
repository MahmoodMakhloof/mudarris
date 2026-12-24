import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../core/pick_sheets.dart';
import '../../core/teacher_copy.dart';
import '../../data/repos/attendance_repository.dart';
import '../../data/repos/money_repository.dart';
import '../../data/repos/profile_repository.dart';
import '../../data/repos/students_repository.dart';
import '../money/collect_payment_sheet.dart';
import '../money/money_labels.dart';
import '../money/money_support.dart';
import 'attendance_labels.dart';
import 'attendance_routes.dart';
import 'qr_scanner.dart';
import 'scan_frame.dart';

/// Attendance at the door: each student card scanned marks today (in the
/// tenant's timezone) present, or late in late mode. Needs `mark_attendance`
/// (fails closed: without it the camera is never opened).
///
/// The door is also where a teacher asks for money, so a student who owes is shown with the sum and a collect button
/// (`view_invoices`, `collect_payments`). Who forgot the card is found by name.
class ScanPage extends StatefulWidget {
  const ScanPage({
    super.key,
    required this.attendance,
    required this.resolver,
    required this.scannerFactory,
    this.students,
    this.money,
    this.profile,
    this.fromGroupId,
  });

  final AttendanceAccess attendance;
  final CardResolver resolver;
  final QrScannerFactory scannerFactory;

  /// To find who has no card by name; without it only a code can be typed.
  final StudentsAccess? students;
  final MoneyAccess? money;
  final ProfileAccess? profile;

  /// The roll call this was opened from.
  final String? fromGroupId;

  @override
  State<ScanPage> createState() => _ScanPageState();
}

/// What a student still owes: every month's rest, and the oldest month to collect first.
typedef _Owing = ({Money all, int months, String month, Money left});

/// The last thing that happened at the door.
class _Outcome {
  const _Outcome.ok(this.student, this.status, this.owing) : error = null;
  const _Outcome.error(this.error)
    : student = null,
      status = null,
      owing = null;

  final StudentRow? student;
  final AttendanceStatus? status;
  final _Owing? owing;
  final String? error;
}

class _ScanPageState extends State<ScanPage> {
  static const _repeatWindow = Duration(seconds: 3);

  QrScanner? _scanner;
  StreamSubscription<String>? _sub;
  final _manual = TextEditingController();
  AttendanceStatus _mode = AttendanceStatus.present;
  _Outcome? _outcome;
  bool _busy = false;
  int _count = 0;
  String? _lastCode;
  DateTime _lastAt = DateTime.fromMillisecondsSinceEpoch(0);
  List<StudentRow> _all = const [];
  TeacherCopy? _copy;

  /// Read while building: `context.can` may not be asked after an await.
  bool _seesMoney = false;

  /// Who was marked on this visit, and the group of the last one.
  final _here = <String>{};
  String? _lastGroup;

  @override
  void initState() {
    super.initState();
    widget.students
        ?.watch(status: StudentStatus.active)
        .first
        .then((l) => _all = [for (final e in l) e.student])
        .ignore();
    loadTeacherCopy(widget.profile).then((c) => _copy = c);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _scanner?.dispose();
    _manual.dispose();
    super.dispose();
  }

  QrScanner _ensureScanner() {
    final existing = _scanner;
    if (existing != null) return existing;
    final s = widget.scannerFactory();
    _scanner = s;
    _sub = s.codes.listen(_onCode);
    return s;
  }

  Future<void> _onCode(String raw) async {
    final now = DateTime.now();
    if (_busy) return;
    if (raw == _lastCode && now.difference(_lastAt) < _repeatWindow) return;
    _lastCode = raw;
    _lastAt = now;
    await _run(() async {
      final student = await widget.resolver.resolve(raw);
      return student == null
          ? const _Outcome.error('مفيش طالب بالكارت ده')
          : _mark(student);
    });
  }

  Future<void> _run(Future<_Outcome> Function() work) async {
    if (_busy) return;
    _busy = true;
    _Outcome out;
    try {
      out = await work();
    } on ScanRejected catch (e) {
      out = _Outcome.error(e.message);
    } on AttendanceDateTooFar catch (e) {
      out = _Outcome.error(e.message);
    } on Object {
      out = const _Outcome.error('متسجّلش. جرّب تاني.');
    } finally {
      _busy = false;
    }
    if (!mounted) return;
    setState(() {
      _outcome = out;
      _count++;
    });
  }

  Future<_Outcome> _mark(StudentRow s) async {
    if (s.status != StudentStatus.active) {
      return const _Outcome.error('الطالب ده متوقف، فماينفعش يتسجّل حضوره');
    }
    final group = s.groupId;
    if (group == null) {
      return const _Outcome.error('الطالب ده مش في مجموعة');
    }
    await widget.attendance.mark(
      studentId: s.id,
      groupId: group,
      date: await widget.attendance.today(),
      status: _mode,
    );
    _here.add(s.id);
    _lastGroup = group;
    return _Outcome.ok(s, _mode, await _owingOf(s));
  }

  /// Null when nothing is owed, or when it is not this user's to see.
  Future<_Owing?> _owingOf(StudentRow s) async {
    final money = widget.money;
    if (money == null || !_seesMoney) return null;
    try {
      final open = [
        for (final v in await money.invoices(
          studentId: s.id,
          statuses: {InvoiceStatus.pending, InvoiceStatus.partial},
        ))
          if (v.displayRemaining.piastres > 0) v,
      ]..sort((a, b) => a.row.month.compareTo(b.row.month));
      if (open.isEmpty) return null;
      var all = Money.zero;
      for (final v in open) {
        all = all + v.displayRemaining;
      }
      return (
        all: all,
        months: open.length,
        month: open.first.row.month,
        left: open.first.displayRemaining,
      );
    } on Object {
      return null; // Attendance never waits for the money.
    }
  }

  Future<void> _collect(_Outcome out) async {
    final s = out.student!;
    final owing = out.owing!;
    _busy = true; // No scan behind the sheet.
    try {
      await runCollectFlow(
        context,
        money: widget.money!,
        student: s,
        month: owing.month,
        remaining: owing.left,
        profile: widget.profile,
        copy: _copy,
      );
    } finally {
      _busy = false;
    }
    final now = await _owingOf(s);
    if (mounted && _outcome == out) {
      setState(() => _outcome = _Outcome.ok(s, out.status, now));
    }
  }

  /// Who is meant by what is typed, a few at most.
  List<StudentRow> get _found {
    final q = _manual.text.trim();
    return q.length < 2
        ? const []
        : _all.where((s) => studentMatches(s, q)).take(5).toList();
  }

  void _pick(StudentRow s) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(_manual.clear);
    _run(() => _mark(s));
  }

  void _submitManual(String typed) {
    final text = typed.trim();
    final found = _found;
    if (text.isEmpty || found.length > 1) return;
    if (found.length == 1) return _pick(found.single);
    setState(_manual.clear);
    _onCode(text);
  }

  /// On to who is missing: the group's roll call, where the rest are marked in one tap.
  void _finish() {
    final group = _lastGroup!;
    if (group == widget.fromGroupId && context.canPop()) return context.pop();
    context.pushReplacement(attendanceRouteFor(group));
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    if (!context.can(kScanPermission)) {
      return const Scaffold(
        body: Center(
          child: MdEmptyState(
            title: 'مش متاح ليك',
            body: 'معندكش صلاحية تسجّل الحضور.',
          ),
        ),
      );
    }
    _seesMoney = context.can(kViewInvoices);
    final scanner = _ensureScanner();
    final out = _outcome;
    final found = _found;
    return Scaffold(
      appBar: const MdAppBar(
        title: 'مسح كارت الحضور',
        section: MdSection.attendance,
      ),
      body: ListView(
        padding: const EdgeInsetsDirectional.all(MdSpace.s4),
        children: [
          ScanFrame(
            pulse: _count,
            ok: out == null ? null : out.error == null,
            child: scanner.preview(context),
          ),
          const SizedBox(height: MdSpace.s3),
          Row(
            spacing: MdSpace.s2,
            children: [
              for (final s in const [
                AttendanceStatus.present,
                AttendanceStatus.late,
              ])
                Expanded(
                  child: PickCell(
                    key: Key('mode:${s.wire}'),
                    label: statusLabelAr(s),
                    section: MdSection.attendance,
                    selected: _mode == s,
                    onTap: () => setState(() => _mode = s),
                  ),
                ),
            ],
          ),
          const SizedBox(height: MdSpace.s3),
          if (out != null) ...[
            MdCard(
              key: Key(out.error == null ? 'scanOk' : 'scanError'),
              child: out.error == null
                  ? _marked(context, out)
                  : Row(
                      children: [
                        Icon(Icons.error_outline, color: c.warn),
                        const SizedBox(width: MdSpace.s3),
                        Expanded(
                          child: Text(
                            out.error!,
                            style: MdType.body.copyWith(color: c.text),
                          ),
                        ),
                      ],
                    ),
            ),
            const SizedBox(height: MdSpace.s3),
          ],
          MdSearchField(
            key: const Key('manualCode'),
            hint: widget.students == null
                ? 'أو اكتب كود الكارت'
                : 'نسي الكارت؟ اكتب اسمه',
            controller: _manual,
            onChanged: (_) => setState(() {}),
            onSubmitted: _submitManual,
          ),
          if (found.isNotEmpty) ...[
            const SizedBox(height: MdSpace.s2),
            MdListGroup(
              children: [
                for (final s in found)
                  MdListRow(
                    key: Key('pick:${s.id}'),
                    title: s.name,
                    subtitle: 'كود ${s.cardCode}',
                    leading: MdAvatar(
                      name: s.name,
                      size: 40,
                      color: MdSection.attendance.color,
                    ),
                    trailing: Icon(statusIcon(_mode), color: c.ok),
                    onTap: () => _pick(s),
                  ),
              ],
            ),
          ],
        ],
      ),
      bottomNavigationBar: _here.isEmpty
          ? null
          : DecoratedBox(
              decoration: BoxDecoration(
                color: c.surface,
                border: Border(top: BorderSide(color: c.hairline)),
              ),
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 16, 10),
                child: MdButton(
                  key: const Key('scanDone'),
                  label: 'سجّلت ${_here.length}، شوف مين غايب',
                  expand: true,
                  onPressed: _finish,
                ),
              ),
            ),
    );
  }

  Widget _marked(BuildContext context, _Outcome out) {
    final c = MdColors.of(context);
    final s = out.student!;
    final owing = out.owing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            MdAvatar(name: s.name, color: c.ok),
            const SizedBox(width: MdSpace.s3),
            Expanded(
              child: Text(s.name, style: MdType.titleL.copyWith(color: c.text)),
            ),
            MdPill(
              label: statusLabelAr(out.status!),
              tone: statusTone(out.status!),
            ),
          ],
        ),
        if (owing != null) ...[
          const SizedBox(height: MdSpace.s3),
          Row(
            key: const Key('scanOwes'),
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'عليه ${egp(owing.all)}',
                      style: MdType.titleM.copyWith(color: c.warn),
                    ),
                    Text(
                      owing.months == 1
                          ? monthLabelAr(owing.month)
                          : '${owing.months} شهور، أولهم ${monthLabelAr(owing.month)}',
                      style: MdType.bodyS.copyWith(color: c.textMuted),
                    ),
                  ],
                ),
              ),
              if (context.can(kCollectPayments))
                MdButton(
                  key: const Key('collectAtDoor'),
                  label: 'تحصيل',
                  dense: true,
                  onPressed: () => _collect(out),
                ),
            ],
          ),
        ],
      ],
    );
  }
}
