import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../core/count_label.dart';
import '../../data/repos/attendance_repository.dart';
import '../../data/repos/follow_up_repository.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/money_repository.dart';
import '../money/receipt_share.dart';
import '../whatsapp/send_round.dart' show owingByStudent;
import '../whatsapp/send_sheet.dart';
import '../whatsapp/templates_repository.dart';
import '../whatsapp/whatsapp_routes.dart';
import 'record_words.dart';

/// The attention list, under the students.
const kFollowUpRoute = '/students/follow-up';

/// The concerns whoever reads the list may see.
Set<Concern> concernsFor(bool Function(String perm) can) => {
  if (can('view_attendance')) Concern.absent,
  if (can('view_results')) Concern.marks,
  if (can('view_homework')) Concern.homework,
  if (can('view_invoices')) Concern.money,
};

/// Who needs attention now, for this page and for the count on the home page.
Future<List<FollowUp>> loadFollowUps({
  required FollowUpAccess followUp,
  required String today,
  required Set<Concern> concerns,
  MoneyAccess? money,
}) async {
  final owing = money == null || !concerns.contains(Concern.money)
      ? const <String, ({List<String> months, Money left})>{}
      : await owingByStudent(money, overdue: true);
  return followUp.needing(
    today: today,
    concerns: concerns,
    owing: {
      for (final e in owing.entries)
        e.key: (months: e.value.months.length, left: e.value.left),
    },
  );
}

/// The students who need a word with the family: missed classes in a row, falling marks, homework not done again and
/// again, or months not paid. Nobody has to look for them, and whoever was dealt with leaves the list until something new
/// happens. Needs `view_students`; each reason also needs its own view permission.
class FollowUpPage extends StatefulWidget {
  const FollowUpPage({
    super.key,
    required this.followUp,
    required this.attendance,
    this.groups,
    this.money,
    this.launch,
  });

  final FollowUpAccess followUp;

  /// Knows the tenant's today.
  final AttendanceAccess attendance;
  final GroupsAccess? groups;
  final MoneyAccess? money;
  final LinkLauncher? launch;

  @override
  State<FollowUpPage> createState() => _FollowUpPageState();
}

class _FollowUpPageState extends State<FollowUpPage> {
  List<FollowUp>? _all;
  Map<String, String> _groups = const {};
  Concern? _only;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!context.canNow(kViewStudents)) return;
    final concerns = concernsFor((p) => context.canNow(p));
    try {
      final list = await loadFollowUps(
        followUp: widget.followUp,
        today: await widget.attendance.today(),
        concerns: concerns,
        money: widget.money,
      );
      final groups = await widget.groups?.watchAll().first;
      if (!mounted) return;
      setState(() {
        _failed = false;
        _all = list;
        _groups = {
          for (final g in groups ?? const <GroupEntry>[])
            g.group.id: g.group.name,
        };
        if (_only != null && !list.any((f) => f.concerns.contains(_only))) {
          _only = null;
        }
      });
    } on Object {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _open(FollowUp f) async {
    await context.push<void>('/students/${f.student.id}');
    if (mounted) await _load();
  }

  Future<void> _message(FollowUp f) async {
    final school = concernsForFamilyAr(f);
    final sent = await showSendSheet(
      context,
      canSend: true,
      studentId: f.student.id,
      send: SendContext(
        // Money has its own message; it is this one only when nothing else is the matter.
        kind: school.isEmpty
            ? TemplateKind.paymentReminder
            : TemplateKind.followUp,
        remaining: f.money?.left,
        concern: school,
      ),
      launch: widget.launch,
    );
    if (sent && mounted) await _dealtWith(f);
  }

  Future<void> _call(FollowUp f) async {
    final phone = canonicalPhone(f.student.parentPhone);
    if (phone == null) return;
    try {
      await (widget.launch ?? launchExternal)(Uri(scheme: 'tel', path: phone));
    } on Object {
      // No phone on a tablet: nothing to say.
    }
  }

  Future<void> _dealtWith(FollowUp f) async {
    await widget.followUp.dealtWith(f);
    if (!mounted) return;
    setState(() => _all = [...?_all]..remove(f));
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('${f.student.name}: اتشال لحد ما يحصل جديد.'),
          action: SnackBarAction(
            label: 'رجّعه',
            onPressed: () async {
              await widget.followUp.bringBack(f.student.id);
              if (mounted) await _load();
            },
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const MdAppBar(title: 'محتاجين متابعة', section: MdSection.people),
    body: PermissionGate(
      perm: kViewStudents,
      child: Builder(builder: _content),
    ),
  );

  Widget _content(BuildContext context) {
    final all = _all;
    if (_failed) {
      return Center(
        child: MdEmptyState(
          title: 'مقدرناش نحمّل القايمة',
          action: MdButton(
            key: const Key('retryFollowUp'),
            label: 'جرّب تاني',
            onPressed: _load,
          ),
        ),
      );
    }
    if (all == null) return const Center(child: CircularProgressIndicator());
    if (all.isEmpty) {
      return const Center(
        child: MdEmptyState(
          key: Key('nobodyToFollow'),
          icon: Icons.check_rounded,
          section: MdSection.people,
          title: 'كله تمام',
          body:
              'هنا بيظهر لوحده اللي يغيب حصتين ورا بعض، أو درجاته تنزل، أو واجبه يتكرر ناقص، أو يتأخر شهرين في الدفع.',
        ),
      );
    }
    final list = _only == null
        ? all
        : [
            for (final f in all)
              if (f.concerns.contains(_only)) f,
          ];
    return ListView(
      padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s6),
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(top: MdSpace.s4),
          child: MdChipBar(
            children: [
              MdChip(
                key: const Key('concern:all'),
                label: 'الكل ${all.length}',
                selected: _only == null,
                onTap: () => setState(() => _only = null),
              ),
              for (final c in Concern.values)
                if (all.where((f) => f.concerns.contains(c)).length case final n
                    when n > 0)
                  MdChip(
                    key: Key('concern:${c.name}'),
                    label: '${_name(c)} $n',
                    selected: _only == c,
                    onTap: () => setState(() => _only = c),
                  ),
            ],
          ),
        ),
        for (final f in list)
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 16, 0),
            child: _Card(
              key: Key('follow:${f.student.id}'),
              item: f,
              group: _groups[f.student.groupId],
              onOpen: () => _open(f),
              onMessage: context.can(kWhatsAppPermission)
                  ? () => _message(f)
                  : null,
              onCall: canonicalPhone(f.student.parentPhone) == null
                  ? null
                  : () => _call(f),
              onDone: () => _dealtWith(f),
            ),
          ),
      ],
    );
  }

  static String _name(Concern c) => switch (c) {
    Concern.absent => 'غياب',
    Concern.marks => 'درجات',
    Concern.homework => 'واجب',
    Concern.money => 'فلوس',
  };
}

(IconData, MdSection) _look(Concern c) => switch (c) {
  Concern.absent => (Icons.person_off_outlined, MdSection.attendance),
  Concern.marks => (Icons.trending_down_rounded, MdSection.exam),
  Concern.homework => (Icons.edit_note_rounded, MdSection.homework),
  Concern.money => (Icons.payments_outlined, MdSection.money),
};

/// One student: why, and the three things to do about it.
class _Card extends StatelessWidget {
  const _Card({
    super.key,
    required this.item,
    required this.group,
    required this.onOpen,
    required this.onMessage,
    required this.onCall,
    required this.onDone,
  });

  final FollowUp item;
  final String? group;
  final VoidCallback onOpen;
  final VoidCallback? onMessage;
  final VoidCallback? onCall;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final id = item.student.id;
    return MdCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: Key('open:$id'),
            onTap: onOpen,
            borderRadius: BorderRadius.circular(MdRadius.md),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.student.name,
                        style: MdType.titleM.copyWith(color: c.text),
                      ),
                      if (group != null)
                        Text(
                          group!,
                          style: MdType.bodyS.copyWith(color: c.textMuted),
                        ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: c.textMuted),
              ],
            ),
          ),
          const SizedBox(height: MdSpace.s2),
          for (final concern in item.concerns)
            Padding(
              padding: const EdgeInsetsDirectional.only(top: MdSpace.s2),
              child: Row(
                children: [
                  MdIconTile(
                    _look(concern).$1,
                    section: _look(concern).$2,
                    size: 32,
                  ),
                  const SizedBox(width: MdSpace.s3),
                  Expanded(
                    child: Text(
                      concernAr(item, concern),
                      style: MdType.bodyStrong.copyWith(color: c.text),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: MdSpace.s4),
          Row(
            spacing: MdSpace.s2,
            children: [
              if (onMessage != null)
                Expanded(
                  child: MdButton(
                    key: Key('message:$id'),
                    label: 'رسالة',
                    icon: Icons.chat_outlined,
                    dense: true,
                    expand: true,
                    onPressed: onMessage,
                  ),
                ),
              if (onCall != null)
                Expanded(
                  child: MdButton(
                    key: Key('call:$id'),
                    label: 'اتصال',
                    icon: Icons.call_outlined,
                    kind: MdButtonKind.secondary,
                    dense: true,
                    expand: true,
                    onPressed: onCall,
                  ),
                ),
              Expanded(
                child: MdButton(
                  key: Key('dealt:$id'),
                  label: 'تمت',
                  icon: Icons.check_rounded,
                  kind: MdButtonKind.ghost,
                  dense: true,
                  expand: true,
                  onPressed: onDone,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// `3 طلاب محتاجين متابعة`, for the pages that lead here.
String followUpCountAr(int n) => switch (n) {
  1 => 'طالب محتاج متابعة',
  _ => '${studentsAr(n)} محتاجين متابعة',
};
