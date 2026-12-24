import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/permission_gate.dart';
import '../../core/count_label.dart';
import '../../core/pdf_out.dart';
import '../../core/teacher_copy.dart';
import '../../data/repos/access_codes_repository.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/profile_repository.dart';
import '../../data/repos/students_repository.dart';
import '../whatsapp/templates_repository.dart';
import 'card_preview.dart';
import 'card_sheet_pdf.dart';

const kManageAccessCodes = 'manage_access_codes';

/// The student cards (A4, 8 to a page), to the printer or as a file for the copy shop. It starts with the active students who
/// have no card yet; the teacher picks a group, everybody, or one who lost his. The card shows the card QR; with
/// `manage_access_codes` it also shows the family QR codes, fetched online (a student whose codes could not be fetched is
/// reported and gets no card, never a half-filled one).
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
    this.rounds,
    this.studentId,
    this.print = printPdf,
    this.share = sharePdf,
  });

  final StudentsAccess students;
  final GroupsAccess? groups;
  final ProfileAccess profile;
  final AccessCodesAccess? accessCodes;

  /// Remembers on this phone who has a card, so a new student is not printed with the whole class again.
  final TemplatesAccess? rounds;

  /// Only this one is picked: a card that was lost.
  final String? studentId;
  final PdfOut print;
  final PdfOut share;

  @override
  State<PrintCardsPage> createState() => _PrintCardsPageState();
}

const _round = 'cards';

class _PrintCardsPageState extends State<PrintCardsPage> {
  final _subs = <StreamSubscription<Object?>>[];
  List<StudentRow>? _all;
  List<GroupRow> _groups = const [];
  TeacherCopy? _copy;
  MdAccent _accent = MdAccent.green;
  Uint8List? _logo;

  /// Who has a card already, as this phone remembers it; null while it is read.
  Set<String>? _have;
  String? _groupId;

  /// Turned on or off by hand.
  final _picked = <String, bool>{};
  PdfOut? _busy;
  String? _error;
  CardLoad? _partial;

  @override
  void initState() {
    super.initState();
    _subs.addAll([
      widget.students.watch(status: StudentStatus.active).listen((l) {
        if (mounted) setState(() => _all = [for (final e in l) e.student]);
      }),
      ?widget.groups?.watchAll().listen((l) {
        if (mounted) setState(() => _groups = [for (final e in l) e.group]);
      }),
      widget.profile.watch().listen((p) {
        if (p == null || !mounted) return;
        setState(() {
          _copy = TeacherCopy(p);
          _accent = accentFromBranding(p.accent) ?? MdAccent.green;
        });
      }),
    ]);
    unawaited(_readHave());
    unawaited(_readLogo());
  }

  Future<void> _readHave() async {
    final have = await widget.rounds?.sentIn(_round);
    if (mounted) setState(() => _have = have?.ids ?? const {});
  }

  Future<void> _readLogo() async {
    final logo = await widget.profile.media(PageMedia.logo);
    if (logo != null && mounted) setState(() => _logo = logo);
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  bool _on(StudentRow s) =>
      _picked[s.id] ??
      (widget.studentId != null
          ? s.id == widget.studentId
          : !_have!.contains(s.id));

  void _choose(void Function() change) => setState(() {
    change();
    _partial = null;
    _error = null;
  });

  Future<void> _send(
    PdfOut out,
    List<StudentRow> list, {
    required bool canCodes,
    bool completeOnly = false,
  }) async {
    final access = widget.accessCodes;
    setState(() {
      _busy = out;
      _error = null;
    });
    try {
      final CardLoad load;
      if (completeOnly && _partial != null) {
        load = _partial!;
      } else {
        load = await loadStudentCards(
          students: list,
          groups: {for (final g in _groups) g.id: g},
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
      final pdf = await buildCardSheet(
        load.cards,
        TeacherCopy(row!),
        accent: _accent,
        logo: _logo,
      );
      if (!await out(pdf, 'student-cards')) return;
      final left = {for (final s in load.missing) s.id};
      final done = {
        for (final s in list)
          if (!left.contains(s.id)) s.id,
      };
      final before = _have ?? const {};
      await _keep(done.difference(before), have: true);
      if (!mounted) return;
      setState(() {
        _partial = null;
        // What was picked by hand is on paper: the next look starts from who is left.
        _picked.clear();
      });
      _tell(done.difference(before));
    } on Object {
      if (mounted) {
        setState(() => _error = 'مقدرناش نجهّز البطاقات. جرّب تاني.');
      }
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _keep(Set<String> ids, {required bool have}) async {
    await widget.rounds?.markAllSent(_round, ids, sent: have);
    if (!mounted) return;
    setState(
      () => _have = have ? {...?_have, ...ids} : ({...?_have}..removeAll(ids)),
    );
  }

  /// A file can be shared and never printed, and only the teacher knows.
  void _tell(Set<String> ids) {
    if (ids.isEmpty || widget.rounds == null) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        mdActionSnackBar(
          message: '${studentsAr(ids.length)} بقى معاهم بطاقات.',
          above: 120,
          action: SnackBarAction(
            label: 'لسه ماتطبعتش',
            onPressed: () => _keep(ids, have: false),
          ),
        ),
      );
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
    final all = _all;
    if (all == null || _have == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (all.isEmpty) {
      return const Center(child: MdEmptyState(title: 'لسه مفيش طلاب'));
    }
    final canCodes =
        context.can(kManageAccessCodes) && widget.accessCodes != null;
    final shown = [
      for (final s in all)
        if (_groupId == null || s.groupId == _groupId) s,
    ];
    final to = [
      for (final s in shown)
        if (_on(s)) s,
    ];
    return Column(
      children: [
        Expanded(
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: _head(context, shown, to, canCodes: canCodes),
              ),
              SliverPadding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 20),
                sliver: SliverList.builder(
                  itemCount: shown.length,
                  itemBuilder: (context, i) => MdListGroup.item(
                    index: i,
                    count: shown.length,
                    child: _row(shown[i]),
                  ),
                ),
              ),
            ],
          ),
        ),
        _bar(context, to, canCodes: canCodes),
      ],
    );
  }

  Widget _head(
    BuildContext context,
    List<StudentRow> shown,
    List<StudentRow> to, {
    required bool canCodes,
  }) {
    final c = MdColors.of(context);
    final copy = _copy;
    final first = to.firstOrNull ?? shown.firstOrNull;
    final group = _groups.where((g) => g.id == first?.groupId).firstOrNull;
    final muted = MdType.bodyS.copyWith(color: c.textMuted);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 14),
        if (_groups.length > 1)
          MdChipBar(
            children: [
              MdChip(
                key: const Key('cardsGroup:all'),
                label: 'الكل',
                selected: _groupId == null,
                onTap: () => _choose(() => _groupId = null),
              ),
              for (final g in _groups)
                MdChip(
                  key: Key('cardsGroup:${g.id}'),
                  label: g.name,
                  selected: _groupId == g.id,
                  color: groupAccent(g.color, g.id).color,
                  onTap: () => _choose(() => _groupId = g.id),
                ),
            ],
          ),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 14, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (first != null && copy != null) ...[
                CardPreview(
                  student: first,
                  copy: copy,
                  accent: _accent,
                  logo: _logo,
                  groupName: group?.name,
                  subject: group?.subject,
                  withFamily: canCodes,
                ),
                const SizedBox(height: MdSpace.s3),
              ],
              Text(
                canCodes
                    ? 'الكود الأول للحضور والامتحانات، والاتنين التانيين بيفتحوا تطبيق العائلة.'
                    : 'البطاقة هتتطبع بكود الحضور بس، من غير أكواد تطبيق العائلة.',
                key: canCodes ? null : const Key('cardsNoCodes'),
                textAlign: TextAlign.center,
                style: muted,
              ),
              const SizedBox(height: MdSpace.s4),
              if (shown.isEmpty)
                const MdEmptyState(title: 'لسه مفيش طلاب في المجموعة')
              else ...[
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'هتطبع لمين؟ (${to.length} من ${shown.length})',
                        style: MdType.titleL.copyWith(color: c.text),
                      ),
                    ),
                    TextButton(
                      key: const Key('cardsAll'),
                      onPressed: _busy != null
                          ? null
                          : () => _choose(() {
                              final on = to.length < shown.length;
                              for (final s in shown) {
                                _picked[s.id] = on;
                              }
                            }),
                      child: Text(
                        to.length < shown.length ? 'علّم الكل' : 'شيل الكل',
                      ),
                    ),
                  ],
                ),
                if (to.isEmpty && shown.every((s) => _have!.contains(s.id)))
                  Text(
                    'كلهم معاهم بطاقات. علّم على اللي بطاقته ضاعت.',
                    key: const Key('cardsAllHave'),
                    style: muted,
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _row(StudentRow s) {
    final on = _on(s);
    return MdListRow(
      key: Key('card:${s.id}'),
      title: s.name,
      subtitle: _have!.contains(s.id) ? 'معاه بطاقة' : null,
      leading: IgnorePointer(
        child: Checkbox(
          value: on,
          onChanged: (_) {},
          visualDensity: VisualDensity.compact,
        ),
      ),
      onTap: _busy != null ? null : () => _choose(() => _picked[s.id] = !on),
    );
  }

  Widget _bar(
    BuildContext context,
    List<StudentRow> to, {
    required bool canCodes,
  }) {
    final c = MdColors.of(context);
    final partial = _partial;
    final idle = _busy == null;
    void send(PdfOut out, {bool completeOnly = false}) =>
        _send(out, to, canCodes: canCodes, completeOnly: completeOnly);
    return Material(
      color: c.surface,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 16, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              if (_error != null)
                Text(_error!, style: MdType.body.copyWith(color: c.warn))
              else if (partial != null)
                Text(
                  'أكواد العائلة ماجتش لـ${studentsAr(partial.missing.length)}: '
                  '${partial.missing.take(3).map((s) => s.name).join('، ')}'
                  '${partial.missing.length > 3 ? '…' : '.'}',
                  key: const Key('cardsMissing'),
                  style: MdType.body.copyWith(color: c.warn),
                )
              else if (to.isNotEmpty)
                Text(
                  '${cardsAr(to.length)} على '
                  '${sheetsAr((to.length / kCardsPerPage).ceil())} A4',
                  key: const Key('cardsSummary'),
                  style: MdType.bodyStrong.copyWith(color: c.text),
                ),
              if (partial != null) ...[
                MdButton(
                  key: const Key('cardsRetry'),
                  label: 'جرّب تاني',
                  expand: true,
                  loading: !idle,
                  onPressed: idle ? () => send(widget.print) : null,
                ),
                if (partial.cards.isNotEmpty)
                  MdButton(
                    key: const Key('cardsPrintComplete'),
                    label: 'اطبع الجاهزة بس',
                    kind: MdButtonKind.secondary,
                    expand: true,
                    onPressed: idle
                        ? () => send(widget.print, completeOnly: true)
                        : null,
                  ),
              ] else
                Row(
                  spacing: 10,
                  children: [
                    Expanded(
                      child: MdButton(
                        key: const Key('cardsPrint'),
                        label: 'اطبع',
                        icon: Icons.print_outlined,
                        expand: true,
                        loading: _busy == widget.print,
                        onPressed: idle && to.isNotEmpty
                            ? () => send(widget.print)
                            : null,
                      ),
                    ),
                    Expanded(
                      child: MdButton(
                        key: const Key('cardsShare'),
                        label: 'ابعت PDF',
                        icon: Icons.ios_share_rounded,
                        kind: MdButtonKind.secondary,
                        expand: true,
                        loading: _busy == widget.share,
                        onPressed: idle && to.isNotEmpty
                            ? () => send(widget.share)
                            : null,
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
