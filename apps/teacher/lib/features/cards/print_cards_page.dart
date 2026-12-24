import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:printing/printing.dart';

import '../../app/permission_gate.dart';
import '../../core/teacher_copy.dart';
import '../../data/repos/access_codes_repository.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/profile_repository.dart';
import '../../data/repos/students_repository.dart';
import 'card_sheet_pdf.dart';

const kManageAccessCodes = 'manage_access_codes';

/// Sends the finished PDF to the printer; tests replace it.
typedef PrintPdf = Future<void> Function(Uint8List pdf, String name);

Future<void> _systemPrint(Uint8List pdf, String name) =>
    Printing.layoutPdf(name: name, onLayout: (_) async => pdf);

/// Prints the student cards (A4, 8 to a page) for the active students, all or
/// of one group. The card shows the card QR; with `manage_access_codes` it also
/// shows the family QR codes, fetched online (a student whose codes could not be
/// fetched is reported and gets no card, never a half-filled one).
///
/// Needs `view_students` (the card carries the student's name and card code,
/// which that permission already shows); fails closed without it.
class PrintCardsPage extends StatefulWidget {
  const PrintCardsPage({
    super.key,
    required this.students,
    required this.profile,
    this.groups,
    this.accessCodes,
    PrintPdf? print,
  }) : _print = print ?? _systemPrint;

  final StudentsAccess students;
  final GroupsAccess? groups;
  final ProfileAccess profile;
  final AccessCodesAccess? accessCodes;
  final PrintPdf _print;

  @override
  State<PrintCardsPage> createState() => _PrintCardsPageState();
}

class _PrintCardsPageState extends State<PrintCardsPage> {
  String? _groupId;
  bool _busy = false;
  String? _error;
  CardLoad? _partial;
  late Stream<List<StudentEntry>> _stream = _open();

  Stream<List<StudentEntry>> _open() =>
      widget.students.watch(groupId: _groupId, status: StudentStatus.active);

  Future<Map<String, GroupRow>> _groupMap() async {
    final g = widget.groups;
    if (g == null) return {};
    final all = await g.watchAll().first;
    return {for (final e in all) e.group.id: e.group};
  }

  Future<void> _print(
    List<StudentRow> list, {
    required bool canCodes,
    bool completeOnly = false,
  }) async {
    final access = widget.accessCodes;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final CardLoad load;
      if (completeOnly && _partial != null) {
        load = _partial!;
      } else {
        load = await loadStudentCards(
          students: list,
          groups: await _groupMap(),
          access: access ?? _NoAccess(),
          canManageCodes: canCodes && access != null,
          // A retry keeps what was fetched and asks only for the missing ones.
          have: _partial?.codes ?? const {},
        );
        if (load.missing.isNotEmpty) {
          if (mounted) setState(() => _partial = load);
          return;
        }
      }
      if (load.cards.isEmpty) return;
      final row = await widget.profile.watch().firstWhere((r) => r != null);
      final pdf = await buildCardSheet(load.cards, TeacherCopy(row!));
      await widget._print(pdf, 'student-cards');
      if (mounted) setState(() => _partial = null);
    } on Object {
      if (mounted) {
        setState(() => _error = 'مقدرناش نجهّز البطاقات. جرّب تاني.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!context.can(kViewStudents)) {
      return const Center(
        child: MdEmptyState(
          title: 'مش متاح ليك',
          body: 'معندكش صلاحية تطبع البطاقات.',
        ),
      );
    }
    final canCodes =
        context.can(kManageAccessCodes) && widget.accessCodes != null;
    final colors = MdColors.of(context);
    return StreamBuilder<List<StudentEntry>>(
      stream: _stream,
      builder: (context, snap) {
        final list = [
          for (final e in snap.data ?? const <StudentEntry>[]) e.student,
        ];
        return ListView(
          padding: const EdgeInsetsDirectional.all(MdSpace.s4),
          children: [
            if (widget.groups != null)
              StreamBuilder<List<GroupEntry>>(
                stream: widget.groups!.watchAll(),
                builder: (context, g) => Wrap(
                  spacing: MdSpace.s2,
                  children: [
                    for (final e in g.data ?? const <GroupEntry>[])
                      FilterChip(
                        key: Key('cardsGroup:${e.group.id}'),
                        label: Text(e.group.name),
                        selected: _groupId == e.group.id,
                        onSelected: (on) => setState(() {
                          _groupId = on ? e.group.id : null;
                          _partial = null;
                          _stream = _open();
                        }),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: MdSpace.s3),
            Text(
              snap.hasData
                  ? '${list.length} طالب نشط، '
                        '${(list.length / kCardsPerPage).ceil()} ورقة'
                  : 'بنحمّل…',
              key: const Key('cardsSummary'),
              style: TextStyle(color: colors.textMuted),
            ),
            if (!canCodes) ...[
              const SizedBox(height: MdSpace.s2),
              Text(
                'البطاقة هتتطبع بكود الحضور بس، من غير أكواد تطبيق العائلة.',
                key: const Key('cardsNoCodes'),
                style: TextStyle(color: colors.textMuted),
              ),
            ],
            const SizedBox(height: MdSpace.s4),
            if (_error != null)
              Padding(
                padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s3),
                child: Text(_error!, style: TextStyle(color: colors.warn)),
              ),
            if (_partial != null) ...[
              Text(
                'أكواد العائلة ماجتش لـ ${_partial!.missing.length} طالب. '
                'بطاقاتهم لسه:',
                key: const Key('cardsMissing'),
                style: TextStyle(color: colors.warn),
              ),
              for (final s in _partial!.missing)
                Padding(
                  padding: const EdgeInsetsDirectional.only(top: MdSpace.s1),
                  child: Text('• ${s.name}'),
                ),
              const SizedBox(height: MdSpace.s3),
              MdButton(
                key: const Key('cardsRetry'),
                label: 'جرّب تاني',
                loading: _busy,
                onPressed: _busy
                    ? null
                    : () => _print(list, canCodes: canCodes),
              ),
              if (_partial!.cards.isNotEmpty) ...[
                const SizedBox(height: MdSpace.s2),
                MdButton(
                  key: const Key('cardsPrintComplete'),
                  label: 'اطبع الجاهزة بس',
                  kind: MdButtonKind.secondary,
                  onPressed: _busy
                      ? null
                      : () => _print(
                          list,
                          canCodes: canCodes,
                          completeOnly: true,
                        ),
                ),
              ],
            ] else
              MdButton(
                key: const Key('cardsPrint'),
                label: 'طباعة البطاقات',
                icon: Icons.print_outlined,
                loading: _busy,
                onPressed: _busy || list.isEmpty
                    ? null
                    : () => _print(list, canCodes: canCodes),
              ),
          ],
        );
      },
    );
  }
}

/// Stands in when the access-codes service is missing (never called: codes are
/// only fetched with a service and the permission).
class _NoAccess implements AccessCodesAccess {
  @override
  Future<AccessCodes> codes(String studentId) => throw UnsupportedError('none');
  @override
  Future<String> rotate(String studentId, AccessScope scope) =>
      throw UnsupportedError('none');
  @override
  Future<List<FamilyDevice>> devices(String studentId) =>
      throw UnsupportedError('none');
  @override
  Future<void> revoke(String studentId, String deviceId) =>
      throw UnsupportedError('none');
  @override
  Future<StudentConsent> consent(String studentId) =>
      throw UnsupportedError('none');
  @override
  Future<StudentConsent> recordConsent(
    String studentId, {
    required bool given,
    String? guardianName,
  }) => throw UnsupportedError('none');
  @override
  Future<MissingConsents> missingConsents() => throw UnsupportedError('none');
}
