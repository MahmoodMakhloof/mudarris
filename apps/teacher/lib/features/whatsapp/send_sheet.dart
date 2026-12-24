import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/app.dart';
import '../../core/teacher_copy.dart';
import '../../data/repos/follow_up_repository.dart';
import '../../data/repos/money_repository.dart' show InvoiceExtra;
import '../money/receipt_share.dart';
import 'template_vars.dart';
import 'templates_repository.dart';

const kWhatsAppOpenFailedAr = 'واتساب مفتحش. اتأكد إنه متسطّب.';
const kSendSheetFailedAr = 'شاشة الإرسال مفتحتش. جرّب تاني.';

/// What the send sheet knows about one message beyond the student.
class SendContext {
  const SendContext({
    this.kind = TemplateKind.paymentReminder,
    this.groupName,
    this.schedule = const [],
    this.month,
    this.months = const [],
    this.amount,
    this.remaining,
    this.extras = const [],
    this.examName,
    this.score,
    this.report,
    this.homework,
    this.concern,
  });

  /// The template chosen first.
  final TemplateKind kind;
  final String? groupName;

  /// The days and hours of that group.
  final List<ScheduleItem> schedule;
  final String? month;

  /// Several months in one message, instead of [month].
  final List<String> months;
  final Money? amount;
  final Money? remaining;

  /// The booklets and books inside [remaining].
  final List<InvoiceExtra> extras;
  final String? examName;
  final String? score;

  /// A month of the student, for the report. Its month is not the [month] of a payment.
  final ({String month, MonthRecord record})? report;

  /// The homework the group owes now.
  final String? homework;

  /// What the family is followed up about.
  final String? concern;

  SendContext of(GroupRow? group) => SendContext(
    kind: kind,
    groupName: groupName ?? group?.name,
    schedule: schedule.isEmpty ? group?.schedule ?? const [] : schedule,
    month: month,
    months: months,
    amount: amount,
    remaining: remaining,
    extras: extras,
    examName: examName,
    score: score,
    report: report,
    homework: homework,
    concern: concern,
  );
}

/// Opens the send sheet for [studentId], or for a [student] who is not among them yet. True once WhatsApp was opened from
/// it. [canSend] is the caller's `send_whatsapp` check; without it nothing opens (fail closed). The student,
/// group, templates and the teacher's title come from the sync layer.
Future<bool> showSendSheet(
  BuildContext context, {
  required bool canSend,
  String? studentId,
  StudentRow? student,
  SendContext send = const SendContext(),
  LinkLauncher? launch,
  Duration loadTimeout = const Duration(seconds: 10),
}) async {
  if (!canSend) return false;
  final sync = AppServices.of(context).sync;
  final templates = sync?.templates;
  final students = sync?.students;
  final profile = sync?.profile;
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (templates == null || students == null || profile == null) return false;
  try {
    final to =
        student ??
        (await students.watchOne(studentId!).first.timeout(loadTimeout))
            ?.student;
    final row = await profile
        .watch()
        .firstWhere((r) => r != null)
        .timeout(loadTimeout);
    if (to == null || !context.mounted) return false;
    GroupRow? group;
    final groups = sync?.groups;
    if (to.groupId != null && groups != null) {
      final all = await groups.watchAll().first.timeout(loadTimeout);
      for (final g in all) {
        if (g.group.id == to.groupId) group = g.group;
      }
    }
    if (!context.mounted) return false;
    final sent = await showModalBottomSheet<bool>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: MdColors.of(context).scrim,
      builder: (sheetContext) => SendSheet(
        templates: templates,
        student: to,
        copy: TeacherCopy(row!),
        canSend: canSend,
        context: send.of(group),
        launch: launch,
        onClose: () => Navigator.of(sheetContext).pop(true),
      ),
    );
    return sent ?? false;
  } on Object {
    messenger?.showSnackBar(const SnackBar(content: Text(kSendSheetFailedAr)));
    return false;
  }
}

/// Pick a template, adjust the rendered text, and open WhatsApp on the
/// guardian's number. Nothing is sent from here: the teacher presses send
/// inside WhatsApp. The send button needs [canSend] (`send_whatsapp`); it is not
/// built without it, and a number that is not a valid Egyptian mobile gets an
/// Arabic error instead of a link.
class SendSheet extends StatefulWidget {
  const SendSheet({
    super.key,
    required this.templates,
    required this.student,
    required this.copy,
    required this.canSend,
    required this.onClose,
    this.context = const SendContext(),
    this.launch,
  });

  final TemplatesAccess templates;
  final StudentRow student;
  final TeacherCopy copy;
  final bool canSend;
  final VoidCallback onClose;
  final SendContext context;
  final LinkLauncher? launch;

  @override
  State<SendSheet> createState() => _SendSheetState();
}

class _SendSheetState extends State<SendSheet> {
  final _text = TextEditingController();
  List<WhatsAppTemplate>? _list;
  String? _selected;
  String? _error;
  bool _busy = false;

  late final Map<String, String> _values = {
    ...templateValues(
      student: widget.student,
      copy: widget.copy,
      groupName: widget.context.groupName,
      schedule: widget.context.schedule,
      month: widget.context.month,
      amount: widget.context.amount,
      remaining: widget.context.remaining,
      extras: widget.context.extras,
      examName: widget.context.examName,
      score: widget.context.score,
      record: widget.context.report?.record,
      concern: widget.context.concern,
    ),
    if (widget.context.months.isNotEmpty)
      kVarMonth: monthsAr(widget.context.months),
  };
  bool _loadFailed = false;

  WhatsAppTemplate? get _template {
    for (final t in _list ?? const <WhatsAppTemplate>[]) {
      if (t.id == _selected) return t;
    }
    return null;
  }

  /// Before a template is chosen the text is treated as parent-addressed.
  bool get _parentAddressed {
    final t = _template;
    return t == null || isParentAddressed(t.kind, t.body);
  }

  WaRecipient? get _recipient =>
      whatsAppRecipient(widget.student, parentAddressed: _parentAddressed);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    _loadFailed = false;
    try {
      final list = await widget.templates.list();
      if (!mounted) return;
      final first = list.where((t) => t.kind == widget.context.kind);
      setState(() {
        _list = list;
        if (list.isNotEmpty) _pick(first.isEmpty ? list.first : first.first);
      });
    } on Object {
      if (mounted) {
        setState(() {
          _list = const [];
          _loadFailed = true;
        });
      }
    }
  }

  void _pick(WhatsAppTemplate t) {
    _selected = t.id;
    final report = widget.context.report;
    _text.text = renderTemplate(t.body, {
      ..._values,
      if (t.kind == TemplateKind.monthReport && report != null)
        kVarMonth: monthsAr([report.month]),
      // The word means the month's count in a report, and the homework itself here.
      if (t.kind == TemplateKind.homework)
        kVarHomework: widget.context.homework ?? '',
    });
  }

  Future<void> _send() async {
    final text = _text.text.trim();
    final uri = whatsAppUri(_recipient, text);
    if (uri == null) {
      setState(
        () => _error = _parentAddressed
            ? kGuardianPhoneMissingAr
            : kInvalidPhoneAr,
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    var ok = false;
    try {
      ok = await (widget.launch ?? launchExternal)(uri);
    } on Object {
      ok = false;
    }
    if (!mounted) return;
    if (ok) {
      setState(() => _busy = false);
      widget.onClose();
    } else {
      setState(() {
        _busy = false;
        _error = kWhatsAppOpenFailedAr;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final list = _list;
    final recipient = _recipient;
    final error = recipient == null
        ? (_parentAddressed ? kGuardianPhoneMissingAr : kInvalidPhoneAr)
        : _error;
    return Material(
      color: c.surfaceRaised,
      borderRadius: const BorderRadius.vertical(
        top: Radius.circular(MdRadius.xl),
      ),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsetsDirectional.only(
            start: MdSpace.s6,
            end: MdSpace.s6,
            top: MdSpace.s6,
            bottom: MdSpace.s6 + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'رسالة واتساب',
                style: MdType.titleL.copyWith(color: c.text),
              ),
              const SizedBox(height: MdSpace.s2),
              Text(
                recipient == null
                    ? widget.student.name
                    : '${widget.student.name} (${recipient.isGuardian ? 'رقم ولي الأمر' : 'رقم الطالب'})',
                style: MdType.body.copyWith(color: c.textMuted),
              ),
              if (recipient != null && !recipient.isGuardian) ...[
                const SizedBox(height: MdSpace.s2),
                Container(
                  key: const Key('fallbackWarning'),
                  padding: const EdgeInsetsDirectional.all(MdSpace.s3),
                  decoration: BoxDecoration(
                    color: c.surface,
                    border: Border.all(color: c.warn),
                    borderRadius: BorderRadius.circular(MdRadius.md),
                  ),
                  child: Text(
                    'تنبيه: رقم ولي الأمر مش متسجّل، فالرسالة هتتبعت لرقم '
                    'الطالب نفسه (${widget.student.name}). اتأكد إنها مناسبة له.',
                    style: MdType.bodyStrong.copyWith(color: c.warn),
                  ),
                ),
              ],
              const SizedBox(height: MdSpace.s4),
              if (list == null)
                const Center(child: CircularProgressIndicator())
              else if (_loadFailed)
                Column(
                  key: const Key('templatesError'),
                  children: [
                    const MdEmptyState(title: 'مقدرناش نحمّل الرسايل الجاهزة'),
                    const SizedBox(height: MdSpace.s2),
                    MdButton(
                      key: const Key('retryTemplates'),
                      label: 'جرّب تاني',
                      kind: MdButtonKind.secondary,
                      onPressed: _load,
                    ),
                  ],
                )
              else if (list.isEmpty)
                const MdEmptyState(title: 'مفيش قوالب')
              else ...[
                Wrap(
                  spacing: MdSpace.s2,
                  runSpacing: MdSpace.s2,
                  children: [
                    for (final t in list)
                      MdChip(
                        key: Key('template:${t.id}'),
                        label: t.title,
                        selected: t.id == _selected,
                        onTap: () => setState(() => _pick(t)),
                      ),
                  ],
                ),
                const SizedBox(height: MdSpace.s4),
                MdTextField(
                  key: const Key('messageText'),
                  label: 'نص الرسالة',
                  controller: _text,
                  maxLines: 8,
                  onChanged: (_) => setState(() => _error = null),
                ),
              ],
              if (error != null) ...[
                const SizedBox(height: MdSpace.s2),
                Text(
                  error,
                  key: const Key('sendError'),
                  style: MdType.caption.copyWith(color: c.warn),
                ),
              ],
              const SizedBox(height: MdSpace.s4),
              if (widget.canSend)
                MdButton(
                  key: const Key('sendWhatsapp'),
                  label: 'فتح واتساب',
                  icon: Icons.send_outlined,
                  expand: true,
                  loading: _busy,
                  onPressed:
                      recipient == null || _text.text.trim().isEmpty || _busy
                      ? null
                      : _send,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
