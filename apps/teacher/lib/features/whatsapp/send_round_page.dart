import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/permission_gate.dart';
import '../../core/teacher_copy.dart';
import '../../core/tenant_clock.dart' show addDays;
import '../../data/repos/access_codes_repository.dart';
import '../../data/repos/attendance_repository.dart';
import '../../data/repos/classes_repository.dart';
import '../../data/repos/exam_results_repository.dart';
import '../../data/repos/exams_repository.dart';
import '../../data/repos/follow_up_repository.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/homework_repository.dart';
import '../../data/repos/money_repository.dart';
import '../../data/repos/profile_repository.dart';
import '../../data/repos/students_repository.dart';
import '../classes/class_words.dart' show chatPickerUri;
import '../money/receipt_share.dart';
import '../settings/billing_form.dart' show kLateDay;
import '../settings/notifications_settings_page.dart' show feeRemindersAr;
import '../settings/settings_widgets.dart' show kManageSettings;
import 'send_round.dart';
import 'send_sheet.dart' show kWhatsAppOpenFailedAr;
import 'template_vars.dart';
import 'templates_repository.dart';
import 'whatsapp_routes.dart';

String sendTitleAr(SendTo to) => switch (to) {
  SendTo.absent => 'أهالي الغايبين',
  SendTo.homework => 'اللي ماعملوش الواجب',
  SendTo.owing => 'تذكير بالمصروفات',
  SendTo.group => 'رسالة لمجموعة',
  SendTo.results => 'نتيجة الامتحان',
  SendTo.report => 'تقرير الشهر',
  SendTo.codes => 'أكواد المتابعة',
  SendTo.consent => 'موافقة ولي الأمر',
};

/// The months a report can be sent for, the likely one first: the month that just ended in its first ten days, else this
/// one.
List<String> reportMonths(String today) {
  if (today.length < 10) return const [];
  final now = today.substring(0, 7);
  final before = addDays('$now-01', -1).substring(0, 7);
  return int.parse(today.substring(8, 10)) <= 10
      ? [before, now]
      : [now, before];
}

/// Stands among the students of a round whose text was put on the group's own chat.
const _groupChat = 'chat';

/// What a text on the group's chat can say; every other variable is about one student.
const _forAll = {kVarGroup, kVarTeacher};

/// One message to many parents, one tap each: the button at the bottom always holds the next parent, opens WhatsApp on
/// their number with the text ready, and moves on. Nothing is sent from here: the teacher presses send in WhatsApp.
///
/// The same words for a whole group go first to the group's own chat, which is one message for everybody.
///
/// Needs `send_whatsapp` and the permission of [to] (fails closed).
class SendRoundPage extends StatefulWidget {
  const SendRoundPage({
    super.key,
    required this.to,
    required this.templates,
    required this.students,
    required this.groups,
    required this.profile,
    this.attendance,
    this.homework,
    this.classes,
    this.money,
    this.accessCodes,
    this.exams,
    this.results,
    this.followUp,
    this.examId,
    this.groupId,
    this.date,
    this.month,
    this.onPayTo,
    this.launch,
  });

  final SendTo to;
  final TemplatesAccess templates;
  final StudentsAccess students;
  final GroupsAccess groups;
  final ProfileAccess profile;
  final AttendanceAccess? attendance;
  final HomeworkAccess? homework;
  final ClassesAccess? classes;
  final MoneyAccess? money;
  final AccessCodesAccess? accessCodes;
  final ExamsAccess? exams;
  final ExamResultsAccess? results;
  final FollowUpAccess? followUp;

  /// The exam whose marks are sent.
  final String? examId;
  final String? groupId;

  /// The day of the absent, or of the homework; the tenant's today when null.
  final String? date;

  /// The month (`YYYY-MM`) of the report; the one that is ending when null.
  final String? month;

  /// Opens the page where the owner names what the fees are transferred to.
  final Future<void> Function()? onPayTo;
  final LinkLauncher? launch;

  @override
  State<SendRoundPage> createState() => _SendRoundPageState();
}

class _SendRoundPageState extends State<SendRoundPage> {
  final _text = TextEditingController();
  late String? _groupId = widget.groupId;
  late String? _month = widget.month;
  String _today = '';
  List<GroupEntry> _groups = const [];
  TeacherCopy? _copy;

  /// The app reminds the parents of the fees by itself.
  bool _reminds = false;
  int _billDay = kLateDay;
  SendRound? _round;
  Set<String> _sent = {};
  bool _failed = false;
  bool _editing = false;
  String? _busy;
  String? _error;

  /// The text is the app's own: a link with the parent's code in it.
  bool get _hasLink => widget.to == SendTo.codes || widget.to == SendTo.consent;

  /// These let the teacher choose the group here.
  bool get _picksGroup =>
      widget.groupId == null &&
      (widget.to == SendTo.group || widget.to == SendTo.report || _hasLink);

  @override
  void initState() {
    super.initState();
    _editing = widget.to == SendTo.group;
    _load();
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _failed = false);
    try {
      final row = await widget.profile
          .watch()
          .firstWhere((r) => r != null)
          .timeout(const Duration(seconds: 10));
      final copy = TeacherCopy(row!);
      final groups = await widget.groups.watchAll().first;
      final today = await (widget.attendance?.today() ?? Future.value(''));
      if (widget.to == SendTo.report) _month ??= reportMonths(today).first;
      final round = await loadSendRound(
        to: widget.to,
        students: widget.students,
        groups: widget.groups,
        copy: copy,
        today: today,
        attendance: widget.attendance,
        homework: widget.homework,
        classes: widget.classes,
        money: widget.money,
        exams: widget.exams,
        results: widget.results,
        accessCodes: widget.accessCodes,
        followUp: widget.followUp,
        examId: widget.examId,
        groupId: _groupId,
        date: widget.date,
        month: _month,
      );
      final sent = await widget.templates.sentIn(round.key);
      if (_text.text.isEmpty && widget.to == SendTo.group) {
        _text.text = sent.text ?? '';
        _editing = sent.text == null;
      } else if (_text.text.isEmpty && !_hasLink) {
        final all = await widget.templates.list();
        final t = all.where((t) => t.kind == round.kind);
        if (t.isNotEmpty) _text.text = t.first.body;
      }
      if (!mounted) return;
      setState(() {
        _copy = copy;
        _reminds = row.feeReminders;
        _billDay = row.billing.billDay;
        _today = today;
        _groups = [
          for (final g in groups)
            if (g.group.status == GroupStatus.active) g,
        ];
        _round = round;
        _sent = sent.ids;
      });
    } on Object {
      if (mounted) setState(() => _failed = true);
    }
  }

  WaRecipient? _recipient(SendItem i) => whatsAppRecipient(
    i.student,
    parentAddressed: _hasLink || isParentAddressed(_round!.kind, _text.text),
  );

  /// The same words for everybody, in one message.
  bool get _fitsChat =>
      widget.to == SendTo.group &&
      _groupId != null &&
      !kTemplateVariables.any(
        (v) => !_forAll.contains(v) && _text.text.contains(v),
      );

  Uri get _chatUri => chatPickerUri(
    renderTemplate(_text.text, {
      kVarGroup: _groups
          .where((g) => g.group.id == _groupId)
          .firstOrNull
          ?.group
          .name,
      kVarTeacher: _copy!.titleWithName,
    }),
  );

  Future<Uri?> _uri(SendItem i) async {
    if (_hasLink) {
      final codes = await widget.accessCodes!.codes(i.student.id);
      return whatsAppShareUri(
        i.student,
        codes,
        _copy!,
        forConsent: widget.to == SendTo.consent,
      );
    }
    return whatsAppUri(_recipient(i), renderTemplate(_text.text, i.values));
  }

  /// To the parent of [i], or to the group's chat when null.
  Future<void> _send(SendItem? i) async {
    if (_busy != null) return;
    final id = i?.student.id ?? _groupChat;
    if (!_hasLink && _text.text.trim().isEmpty) {
      setState(() {
        _editing = true;
        _error = 'اكتب الرسالة الأول.';
      });
      return;
    }
    setState(() {
      _busy = id;
      _error = null;
    });
    String? error;
    try {
      final uri = i == null ? _chatUri : await _uri(i);
      final ok = uri != null && await (widget.launch ?? launchExternal)(uri);
      if (ok) {
        await widget.templates.markSent(
          _round!.key,
          id,
          text: widget.to == SendTo.group ? _text.text : null,
        );
        _sent = {..._sent, id};
      } else {
        error = kWhatsAppOpenFailedAr;
      }
    } on ApiException catch (e) {
      error = e.status == 0 ? 'مفيش إنترنت.' : errorMessageAr(e.code);
    } on Object {
      error = kWhatsAppOpenFailedAr;
    }
    if (!mounted) return;
    setState(() {
      _busy = null;
      _error = error;
      if (error == null) _editing = false;
    });
  }

  /// Another message to the same group on the same day.
  Future<void> _startOver() async {
    await widget.templates.forgetRound(_round!.key);
    if (!mounted) return;
    setState(() {
      _text.clear();
      _sent = {};
      _editing = true;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: MdAppBar(title: sendTitleAr(widget.to), section: MdSection.message),
    body: PermissionGate(
      perm: kWhatsAppPermission,
      child: PermissionGate(
        perm: widget.to.perm,
        child: Builder(builder: _content),
      ),
    ),
  );

  Widget _content(BuildContext context) {
    if (_failed) {
      return Center(
        child: MdEmptyState(
          title: 'مقدرناش نحمّل الأسامي',
          action: MdButton(
            key: const Key('retryRound'),
            label: 'جرّب تاني',
            onPressed: _load,
          ),
        ),
      );
    }
    final round = _round;
    if (round == null) return const Center(child: CircularProgressIndicator());
    final reachable = [
      for (final i in round.items)
        if (_recipient(i) != null) i,
    ];
    final left = [
      for (final i in reachable)
        if (!_sent.contains(i.student.id)) i,
    ];
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s6),
            children: [
              if (round.items.isNotEmpty)
                _Progress(
                  done: reachable.length - left.length,
                  total: reachable.length,
                  onChat: _sent.contains(_groupChat),
                ),
              if (widget.to == SendTo.report)
                Padding(
                  padding: const EdgeInsetsDirectional.only(top: MdSpace.s3),
                  child: MdChipBar(
                    children: [
                      for (final m in reportMonths(_today).reversed)
                        MdChip(
                          key: Key('month:$m'),
                          label: monthsAr([m]),
                          selected: _month == m,
                          onTap: () {
                            _month = m;
                            _load();
                          },
                        ),
                    ],
                  ),
                ),
              if (_picksGroup)
                Padding(
                  padding: const EdgeInsetsDirectional.only(top: MdSpace.s3),
                  child: MdChipBar(
                    children: [
                      for (final g in _groups)
                        MdChip(
                          key: Key('toGroup:${g.group.id}'),
                          label: g.group.name,
                          color: groupAccent(g.group.color, g.group.id).color,
                          selected: _groupId == g.group.id,
                          onTap: () {
                            _groupId = _groupId == g.group.id
                                ? null
                                : g.group.id;
                            _load();
                          },
                        ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 14, 16, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!_hasLink) ...[
                      _message(context, round),
                      const SizedBox(height: MdSpace.s3),
                    ],
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(
                          bottom: MdSpace.s3,
                        ),
                        child: Text(
                          _error!,
                          key: const Key('roundError'),
                          style: MdType.bodyStrong.copyWith(
                            color: MdColors.of(context).warn,
                          ),
                        ),
                      ),
                    if (round.items.isEmpty)
                      _nobody()
                    else
                      MdListGroup(
                        children: [for (final i in round.items) _row(i)],
                      ),
                    if (widget.to == SendTo.owing) ..._offers(context),
                  ],
                ),
              ),
            ],
          ),
        ),
        _BottomBar(_actions(left.firstOrNull)),
      ],
    );
  }

  /// What saves him this page next time: a number in every reminder, and the app reminding by itself.
  List<Widget> _offers(BuildContext context) {
    final rows = [
      if (widget.onPayTo != null &&
          _copy!.payTo.isEmpty &&
          context.can(kOwnerOnly))
        MdListRow(
          key: const Key('addPayTo'),
          title: 'ضيف رقم محفظتك أو إنستاباي',
          subtitle: 'مرة واحدة، ويتكتب لوحده في كل تذكير',
          leading: const MdIconTile(
            Icons.send_to_mobile_outlined,
            section: MdSection.money,
          ),
          trailing: const Icon(Icons.chevron_right_rounded, size: 20),
          onTap: () async {
            await widget.onPayTo!();
            if (mounted) await _load();
          },
        ),
      if (context.can(kManageSettings))
        MdListRow(
          title: 'خلي التطبيق يفكّرهم لوحده',
          subtitle: feeRemindersAr(_billDay),
          subtitleLines: 4,
          leading: const MdIconTile(
            Icons.notifications_active_outlined,
            section: MdSection.money,
          ),
          trailing: Switch(
            key: const Key('feeReminders'),
            value: _reminds,
            onChanged: _setReminds,
          ),
        ),
    ];
    return rows.isEmpty
        ? const []
        : [MdListGroup(children: rows), const SizedBox(height: MdSpace.s3)];
  }

  Future<void> _setReminds(bool on) async {
    setState(() => _reminds = on);
    try {
      await widget.profile.patch({'feeReminders': on});
    } on Object {
      if (mounted) setState(() => _reminds = !on);
    }
  }

  /// The likely one first: the group's chat for a text that nobody got yet, else the [next] parent.
  List<Widget> _actions(SendItem? next) {
    final onChat = _sent.contains(_groupChat);
    final chatFirst = _fitsChat && !onChat && _sent.isEmpty;
    final again =
        widget.to == SendTo.group &&
        _sent.isNotEmpty &&
        (onChat || next == null);
    MdButtonKind kind({required bool first}) =>
        first ? MdButtonKind.primary : MdButtonKind.secondary;
    return [
      if (_fitsChat && !onChat)
        MdButton(
          key: const Key('sendToChat'),
          label: 'ابعت على جروب المجموعة',
          icon: Icons.groups_outlined,
          expand: true,
          kind: kind(first: chatFirst || next == null),
          loading: _busy == _groupChat,
          onPressed: _busy == null ? () => _send(null) : null,
        ),
      if (again)
        MdButton(
          key: const Key('newRound'),
          label: 'رسالة تانية للمجموعة',
          icon: Icons.edit_outlined,
          expand: true,
          kind: kind(first: onChat || !_fitsChat),
          onPressed: _busy == null ? _startOver : null,
        ),
      if (next != null)
        MdButton(
          key: const Key('sendNext'),
          label: 'ابعت لولي أمر ${next.student.name}',
          icon: Icons.send_rounded,
          expand: true,
          kind: kind(first: !chatFirst && !onChat),
          loading: _busy != null && _busy != _groupChat,
          onPressed: _busy == null ? () => _send(next) : null,
        ),
    ];
  }

  Widget _nobody() => switch (widget.to) {
    SendTo.absent => const MdEmptyState(
      icon: Icons.check_rounded,
      title: 'مفيش غياب متسجّل',
      body: 'لما تسجّل غايبين في الحضور هتلاقي أهاليهم هنا.',
    ),
    SendTo.homework => const MdEmptyState(
      icon: Icons.check_rounded,
      title: 'مفيش حد ناقص واجب',
      body: 'لما تسجّل واجب ماتعملش هتلاقي أهالي الطلاب هنا.',
    ),
    SendTo.owing => const MdEmptyState(
      icon: Icons.check_rounded,
      title: 'الكل دافع',
      body: 'مفيش حد عليه فلوس دلوقتي.',
    ),
    SendTo.results => const MdEmptyState(
      icon: Icons.quiz_outlined,
      title: 'لسه مفيش نتايج',
    ),
    SendTo.report => const MdEmptyState(
      icon: Icons.assignment_outlined,
      title: 'مفيش حاجة في الشهر ده',
      body: 'التقرير بيتعمل من الحضور والواجب والامتحانات اللي سجّلتها.',
    ),
    SendTo.consent => const MdEmptyState(
      icon: Icons.check_rounded,
      title: 'الكل وافق',
      body: 'مفيش ولي أمر ناقص موافقته هنا.',
    ),
    SendTo.group when _groupId == null => const MdEmptyState(
      icon: Icons.layers_outlined,
      title: 'اختار المجموعة',
    ),
    _ => const MdEmptyState(
      icon: Icons.people_outline_rounded,
      title: 'المجموعة لسه من غير طلاب',
    ),
  };

  Widget _message(BuildContext context, SendRound round) {
    final c = MdColors.of(context);
    if (_editing) {
      return MdTextField(
        key: const Key('roundText'),
        label: 'الرسالة',
        hint: 'مثلًا: حصة بكرة الساعة 6 بدل 5.',
        controller: _text,
        maxLines: 6,
        onChanged: (_) => setState(() => _error = null),
      );
    }
    final sample = round.items.isEmpty
        ? _text.text
        : renderTemplate(_text.text, round.items.first.values);
    return MdCard(
      key: const Key('roundPreview'),
      onTap: () => setState(() => _editing = true),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            // The whole of it: what is read here is what goes out, and a mark is on the last line but one.
            child: Text(sample, style: MdType.body.copyWith(color: c.text)),
          ),
          const SizedBox(width: MdSpace.s2),
          Icon(Icons.edit_outlined, size: 20, color: c.textMuted),
        ],
      ),
    );
  }

  Widget _row(SendItem i) {
    final s = i.student;
    final reachable = _recipient(i) != null;
    final sent = _sent.contains(s.id);
    final report = widget.to == SendTo.report;
    final owed = report ? '' : i.values[kVarRemaining] ?? '';
    final score = report
        ? [
            if (i.values[kVarAttendance] case final v? when v.isNotEmpty)
              'حضور $v',
            if (i.values[kVarHomework] case final v? when v.isNotEmpty)
              'واجب $v',
          ].join('، ')
        : i.values[kVarScore] ?? '';
    return MdListRow(
      key: Key('to:${s.id}'),
      title: s.name,
      subtitle: owed.isNotEmpty
          ? 'عليه $owed'
          : score.isNotEmpty
          ? score
          : i.values[kVarGroup],
      leading: MdAvatar(name: s.name, size: 44, color: MdSection.message.color),
      trailing: _busy == s.id
          ? const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            )
          : !reachable
          ? const MdPill(label: 'مفيش رقم', tone: MdPillTone.warn)
          : sent
          ? const MdPill(label: 'اتبعت', tone: MdPillTone.ok)
          : const Icon(Icons.send_outlined, size: 20),
      onTap: reachable
          ? () => _send(i)
          : context.can(kEditStudents)
          ? () => context.push('/students/${s.id}/edit')
          : null,
    );
  }
}

/// How far the round is, in figures.
class _Progress extends StatelessWidget {
  const _Progress({
    required this.done,
    required this.total,
    this.onChat = false,
  });

  final int done;
  final int total;

  /// It is on the group's own chat, whoever of the parents got it alone.
  final bool onChat;

  @override
  Widget build(BuildContext context) => MdBand(
    section: MdSection.message,
    child: Builder(
      builder: (context) {
        final on = MdColors.of(context).text;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              onChat
                  ? 'اتبعت على الجروب'
                  : total > 0 && done == total
                  ? 'اتبعت للكل'
                  : 'اتبعت $done من $total',
              key: const Key('roundProgress'),
              style: MdType.displayL.copyWith(color: on),
            ),
            const SizedBox(height: MdSpace.s2),
            MdProgressBar(
              value: onChat
                  ? 1
                  : total == 0
                  ? 0
                  : done / total,
              height: 14,
              color: on,
              track: on.withValues(alpha: 0.24),
            ),
          ],
        );
      },
    ),
  );
}

/// The buttons that stay over the edge of the screen; nothing at all when there is nothing to press.
class _BottomBar extends StatelessWidget {
  const _BottomBar(this.buttons);

  final List<Widget> buttons;

  @override
  Widget build(BuildContext context) {
    if (buttons.isEmpty) return const SizedBox.shrink();
    final c = MdColors.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.hairline)),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 16, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: buttons,
        ),
      ),
    );
  }
}
