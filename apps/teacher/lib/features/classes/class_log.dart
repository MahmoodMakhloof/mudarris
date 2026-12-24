import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../core/day_label.dart';
import '../../core/pick_sheets.dart';
import '../../data/repos/classes_repository.dart';
import '../../data/repos/question_bank_repository.dart';
import '../../data/repos/session_support.dart' show SessionDateTooFar;
import '../money/receipt_share.dart' show LinkLauncher, launchExternal;
import 'class_words.dart';

/// Saves a change about classes and, when the teacher asked, opens WhatsApp with [message] written. What went wrong is
/// said at the foot of the page.
Future<bool> saveAndTell(
  BuildContext context, {
  required Future<void> Function() save,
  String? message,
  LinkLauncher? launch,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  void say(String text) => messenger
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
  try {
    await save();
  } on SessionDateTooFar catch (e) {
    say(e.message);
    return false;
  } on Object {
    say('متحفظش. جرّب تاني.');
    return false;
  }
  if (message == null) return true;
  try {
    if (await (launch ?? launchExternal)(chatPickerUri(message))) return true;
  } on Object {
    // The same as an answer of no.
  }
  say('اتحفظ، بس واتساب مافتحش.');
  return true;
}

/// Asks what a class was about and what homework it left, and saves it.
Future<void> writeClassLog(
  BuildContext context, {
  required ClassesAccess classes,
  required GroupRow group,
  required String date,
  QuestionBankAccess? bank,
  LinkLauncher? launch,
}) async {
  final days = await classes.watchGroup(group.id).first;
  final row = days.where((e) => e.row.date == date).firstOrNull?.row;
  final last = lastBefore(days, date).topic;
  var lessons = const <String>[];
  try {
    final own = await bank?.watchLessons().first ?? const <LessonEntry>[];
    lessons = nextLessons(
      [for (final e in own) e.lesson],
      group,
      after: last?.topic,
    );
  } on Object {
    // Only a help with the typing.
  }
  if (!context.mounted) return;
  final r = await showBandSheet<_Log>(
    context,
    (_) => _LogSheet(
      title: '${group.name}، ${dayLabelAr(date)}',
      topic: row?.topic ?? '',
      homework: row?.homework ?? '',
      last: last,
      lessons: lessons,
    ),
  );
  if (r == null || !context.mounted) return;
  await saveAndTell(
    context,
    save: () => classes.log(
      groupId: group.id,
      date: date,
      topic: r.topic,
      homework: r.homework,
    ),
    message: r.tell
        ? classMessage(group, date, topic: r.topic, homework: r.homework)
        : null,
    launch: launch,
  );
}

typedef _Log = ({String topic, String homework, bool tell});

class _LogSheet extends StatefulWidget {
  const _LogSheet({
    required this.title,
    required this.topic,
    required this.homework,
    required this.last,
    required this.lessons,
  });

  final String title;
  final String topic;
  final String homework;
  final ClassDayRow? last;
  final List<String> lessons;

  @override
  State<_LogSheet> createState() => _LogSheetState();
}

class _LogSheetState extends State<_LogSheet> {
  late final _topic = TextEditingController(text: widget.topic)
    ..addListener(() => setState(() {}));
  late final _homework = TextEditingController(text: widget.homework)
    ..addListener(() => setState(() {}));

  @override
  void dispose() {
    _topic.dispose();
    _homework.dispose();
    super.dispose();
  }

  static const _and = '، ';

  List<String> get _parts => [
    for (final p in _topic.text.split('،'))
      if (p.trim().isNotEmpty) p.trim(),
  ];

  void _toggle(String lesson) {
    final parts = _parts;
    if (!parts.remove(lesson)) parts.add(lesson);
    final text = parts.join(_and);
    if (text.length > kMaxTopic) return;
    _topic.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  bool get _changed =>
      _topic.text.trim() != widget.topic ||
      _homework.text.trim() != widget.homework;
  bool get _empty =>
      _topic.text.trim().isEmpty && _homework.text.trim().isEmpty;

  void _done({required bool tell}) => Navigator.of(context).pop((
    topic: _topic.text.trim(),
    homework: _homework.text.trim(),
    tell: tell,
  ));

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final last = widget.last;
    final parts = _parts;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BandSheetHead(
          title: 'الشرح والواجب',
          section: MdSection.homework,
          value: Builder(
            builder: (context) => Text(
              widget.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: MdType.bodyL.copyWith(color: MdColors.of(context).text),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 14, 16, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MdTextField(
                key: const Key('logTopic'),
                label: 'اتشرح إيه؟',
                hint: 'اسم الدرس أو الجزء اللي اتشرح',
                controller: _topic,
                maxLength: kMaxTopic,
                textInputAction: TextInputAction.next,
              ),
              if (last != null)
                Padding(
                  padding: const EdgeInsetsDirectional.only(top: 6),
                  child: Text(
                    'المرة اللي فاتت: ${last.topic}',
                    key: const Key('lastTopic'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: MdType.bodyS.copyWith(color: c.textMuted),
                  ),
                ),
              if (widget.lessons.isNotEmpty) ...[
                const SizedBox(height: MdSpace.s2),
                MdChipBar(
                  padding: EdgeInsetsDirectional.zero,
                  children: [
                    for (final l in widget.lessons)
                      MdChip(
                        key: Key('lesson:$l'),
                        label: l,
                        selected: parts.contains(l),
                        onTap: () => _toggle(l),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: MdSpace.s4),
              MdTextField(
                key: const Key('logHomework'),
                label: 'الواجب للحصة الجاية',
                hint: 'مثلًا: صفحة 40 من 1 لـ10',
                controller: _homework,
                maxLines: 3,
                maxLength: kMaxHomeworkText,
                keyboardType: TextInputType.multiline,
              ),
              const SizedBox(height: 6),
              Text(
                'اللي معاهم تطبيق العائلة بيوصلهم الواجب لوحده.',
                style: MdType.bodyS.copyWith(color: c.textMuted),
              ),
              const SizedBox(height: MdSpace.s4),
              MdButton(
                key: const Key('saveLog'),
                label: 'احفظ',
                expand: true,
                onPressed: _changed ? () => _done(tell: false) : null,
              ),
              const SizedBox(height: MdSpace.s2),
              MdButton(
                key: const Key('saveLogAndTell'),
                label: _changed ? 'احفظ وابعت للجروب' : 'ابعت للجروب',
                icon: Icons.chat_outlined,
                kind: MdButtonKind.ghost,
                expand: true,
                onPressed: _empty ? null : () => _done(tell: true),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// What a class was about: an invitation to write it while nothing is written, then the words themselves.
class ClassLogCard extends StatelessWidget {
  const ClassLogCard({
    super.key,
    required this.day,
    required this.pending,
    required this.onWrite,
  });

  /// The day's row, when it has one.
  final ClassDayRow? day;
  final bool pending;

  /// Opens the sheet; null for somebody who only reads.
  final VoidCallback? onWrite;

  @override
  Widget build(BuildContext context) {
    final topic = day?.topic, homework = day?.homework;
    if (topic == null && homework == null) {
      return onWrite == null
          ? const SizedBox.shrink()
          : MdListRow(
              title: 'اتشرح إيه؟ والواجب إيه؟',
              subtitle: 'يوصل للأهالي، وتعرف وقفت فين المرة الجاية',
              leading: const MdIconTile(
                Icons.menu_book_outlined,
                section: MdSection.homework,
                size: 46,
              ),
              trailing: const Icon(Icons.edit_outlined, size: 20),
              onTap: onWrite,
            );
    }
    final c = MdColors.of(context);
    return MdCard(
      onTap: onWrite,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (topic != null) LabelledWords('اتشرح', topic),
                if (topic != null && homework != null)
                  const SizedBox(height: 10),
                if (homework != null) LabelledWords('الواجب', homework),
              ],
            ),
          ),
          if (pending)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 8),
              child: Icon(
                Icons.cloud_upload_outlined,
                size: 16,
                color: c.textMuted,
              ),
            ),
          if (onWrite != null)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 8),
              child: Icon(Icons.edit_outlined, size: 20, color: c.text),
            ),
        ],
      ),
    );
  }
}

/// A small label over what somebody wrote.
class LabelledWords extends StatelessWidget {
  const LabelledWords(this.label, this.words, {super.key, this.maxLines});

  final String label;
  final String words;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: MdType.bodyS.copyWith(color: c.textMuted)),
        MdReadText(
          words,
          maxLines: maxLines,
          overflow: maxLines == null ? null : TextOverflow.ellipsis,
          style: MdType.bodyL.copyWith(color: c.text),
        ),
      ],
    );
  }
}
