import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../data/repos/attendance_repository.dart';
import 'attendance_labels.dart';
import 'attendance_routes.dart';
import 'qr_scanner.dart';
import 'scan_frame.dart';

/// Attendance at the door: each student card scanned marks today (in the
/// tenant's timezone) present, or late in late mode. Needs `mark_attendance`
/// (fails closed: without it the camera is never opened).
class ScanPage extends StatefulWidget {
  const ScanPage({
    super.key,
    required this.attendance,
    required this.resolver,
    required this.scannerFactory,
  });

  final AttendanceAccess attendance;
  final CardResolver resolver;
  final QrScannerFactory scannerFactory;

  @override
  State<ScanPage> createState() => _ScanPageState();
}

/// The last thing that happened at the door.
class _Outcome {
  const _Outcome.ok(this.name, this.status) : error = null;
  const _Outcome.error(this.error) : name = null, status = null;

  final String? name;
  final AttendanceStatus? status;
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
    _busy = true;
    _lastCode = raw;
    _lastAt = now;
    _Outcome out;
    try {
      final student = await widget.resolver.resolve(raw);
      if (student == null) {
        out = const _Outcome.error('لا يوجد طالب بهذا الكارت');
      } else if (student.status != StudentStatus.active) {
        out = const _Outcome.error('هذا الطالب غير نشط، ولا يمكن تسجيل حضوره');
      } else if (student.groupId == null) {
        out = const _Outcome.error('هذا الطالب غير مسجّل في مجموعة');
      } else {
        await widget.attendance.mark(
          studentId: student.id,
          groupId: student.groupId!,
          date: await widget.attendance.today(),
          status: _mode,
        );
        out = _Outcome.ok(student.name, _mode);
      }
    } on ScanRejected catch (e) {
      out = _Outcome.error(e.message);
    } on AttendanceDateTooFar catch (e) {
      out = _Outcome.error(e.message);
    } on Object {
      out = const _Outcome.error('تعذّر التسجيل. حاول مرة أخرى.');
    } finally {
      _busy = false;
    }
    if (!mounted) return;
    setState(() {
      _outcome = out;
      _count++;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    if (!context.can(kScanPermission)) {
      return const Scaffold(
        body: Center(
          child: MdEmptyState(
            title: 'غير متاح',
            body: 'ليس لديك صلاحية تسجيل الحضور.',
          ),
        ),
      );
    }
    final scanner = _ensureScanner();
    final out = _outcome;
    return Scaffold(
      appBar: AppBar(title: const Text('مسح كارت الحضور')),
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
            children: [
              for (final s in const [
                AttendanceStatus.present,
                AttendanceStatus.late,
              ])
                Expanded(
                  child: Padding(
                    padding: const EdgeInsetsDirectional.only(end: MdSpace.s2),
                    child: MdButton(
                      key: Key('mode:${s.wire}'),
                      label: statusLabelAr(s),
                      icon: statusIcon(s),
                      kind: _mode == s
                          ? MdButtonKind.secondary
                          : MdButtonKind.ghost,
                      onPressed: () => setState(() => _mode = s),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: MdSpace.s3),
          if (out != null)
            MdCard(
              key: Key(out.error == null ? 'scanOk' : 'scanError'),
              child: out.error == null
                  ? Row(
                      children: [
                        MdAvatar(name: out.name!, color: c.ok),
                        const SizedBox(width: MdSpace.s3),
                        Expanded(
                          child: Text(
                            out.name!,
                            style: MdType.titleM.copyWith(color: c.text),
                          ),
                        ),
                        MdPill(
                          label: statusLabelAr(out.status!),
                          tone: statusTone(out.status!),
                        ),
                      ],
                    )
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
          const SizedBox(height: MdSpace.s4),
          MdTextField(
            key: const Key('manualCode'),
            label: 'أو اكتب كود الكارت',
            controller: _manual,
            textDirection: TextDirection.ltr,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submitManual(),
          ),
          const SizedBox(height: MdSpace.s2),
          MdButton(
            key: const Key('manualGo'),
            label: 'تسجيل',
            kind: MdButtonKind.secondary,
            onPressed: _submitManual,
          ),
        ],
      ),
    );
  }

  void _submitManual() {
    final v = _manual.text;
    _manual.clear();
    _onCode(v);
  }
}
