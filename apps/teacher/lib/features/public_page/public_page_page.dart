import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../app/env.dart';
import '../../core/egypt_defaults.dart';
import '../../core/pdf_out.dart';
import '../../core/teacher_copy.dart';
import '../../data/repos/profile_repository.dart';
import '../classes/class_words.dart' show chatPickerUri;
import '../money/money_support.dart' show MoneyDialogShell, showMoneyDialog;
import '../money/receipt_share.dart' show LinkLauncher, launchExternal;
import '../settings/settings_widgets.dart';
import 'page_media.dart';
import 'page_poster_pdf.dart';
import 'page_preview.dart';

const kPublicPageRoute = '/more/settings/page';
const kPageWordsRoute = '/more/settings/page/words';
const kPageLinksRoute = '/more/settings/links';

const Map<MdAccent, String> kAccentNames = {
  MdAccent.green: 'أخضر',
  MdAccent.blue: 'أزرق',
  MdAccent.cyan: 'فيروزي',
  MdAccent.violet: 'بنفسجي',
  MdAccent.pink: 'وردي',
  MdAccent.orange: 'برتقالي',
  MdAccent.brown: 'بني',
  MdAccent.navy: 'كحلي',
  MdAccent.slate: 'رمادي',
};

/// Lets the teacher choose a picture; null when he changed his mind. Tests pass their own.
typedef PagePicker = Future<Uint8List?> Function();

/// The gallery, already made smaller: a phone's photo is four times what a cover needs.
Future<Uint8List?> pickPagePicture() async {
  final file = await ImagePicker().pickImage(
    source: ImageSource.gallery,
    maxWidth: 2400,
    maxHeight: 2400,
  );
  return file?.readAsBytes();
}

/// His page on the website, all of it from the phone: how it looks now, how to send it, its colour and pictures (the family
/// app wears them too), what it says and shows, and a poster with its code. What is changed here is saved at once.
class PublicPagePage extends StatefulWidget {
  const PublicPagePage({
    super.key,
    required this.profile,
    required this.onOpen,
    this.pick = pickPagePicture,
    this.launch,
    this.print = printPdf,
    this.share = sharePdf,
  });

  final ProfileAccess profile;
  final void Function(String route) onOpen;
  final PagePicker pick;
  final LinkLauncher? launch;
  final PdfOut print;
  final PdfOut share;

  @override
  State<PublicPagePage> createState() => _PublicPagePageState();
}

class _PublicPagePageState extends State<PublicPagePage> {
  StreamSubscription<TeacherProfileRow?>? _sub;
  TeacherProfileRow? _row;
  String? _slug;
  bool _slugAsked = false;
  final _pictures = <PageMedia, Uint8List?>{};
  final _versions = <PageMedia, String?>{};
  PageMedia? _busy;
  PdfOut? _printing;
  final _errors = <PageMedia, String>{};

  @override
  void initState() {
    super.initState();
    _sub = widget.profile.watch().listen((p) {
      if (p == null || !mounted) return;
      setState(() => _row = p);
      _readPicture(PageMedia.logo, p.logoVersion);
      _readPicture(PageMedia.cover, p.coverVersion);
    }, onError: (Object _) {});
    unawaited(_readSlug());
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }

  Future<void> _readSlug() async {
    final known = await widget.profile.knownSlug();
    if (mounted && known != null) setState(() => _slug = known);
    try {
      final now = await widget.profile.currentSlug();
      if (mounted) setState(() => _slug = now);
    } on Object {
      // Without the net the last one heard stays.
    }
    if (mounted) setState(() => _slugAsked = true);
  }

  Future<void> _readPicture(PageMedia kind, String? version) async {
    if (_versions.containsKey(kind) && _versions[kind] == version) return;
    _versions[kind] = version;
    final bytes = await widget.profile.media(kind);
    if (mounted) setState(() => _pictures[kind] = bytes);
  }

  Uri get _url => Uri.parse('${Env.webBaseUrl}/$_slug');
  String get _address => '${Uri.parse(Env.webBaseUrl).host}/$_slug';

  void _say(String text) => ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _patch(Map<String, dynamic> fields) async {
    try {
      await widget.profile.patch(fields);
    } on Object {
      if (mounted) _say('متحفظش. جرّب تاني.');
    }
  }

  Future<void> _open(Uri uri) async {
    var ok = false;
    try {
      ok = await (widget.launch ?? launchExternal)(uri);
    } on Object {
      // Said below.
    }
    if (!ok && mounted) _say('ماتفتحش. جرّب تاني.');
  }

  Future<void> _send() {
    final name = TeacherCopy(_row!).titleWithName;
    return _open(
      chatPickerUri(
        _row!.registrationOpen
            ? 'صفحة $name: المواعيد، والتسجيل من الموبايل.\n$_url'
            : 'صفحة $name: المواعيد وطرق التواصل.\n$_url',
      ),
    );
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: '$_url'));
    if (mounted) _say('الرابط اتنسخ');
  }

  void _showCode() => showMoneyDialog<void>(
    context,
    (context) => MoneyDialogShell(
      title: 'كود صفحتك',
      content: [
        Text(
          _row!.registrationOpen
              ? 'ولي الأمر يصوّره بكاميرا موبايله، ويسجّل ابنه.'
              : 'اللي يصوّره بكاميرا موبايله تتفتحله صفحتك.',
          style: MdType.body.copyWith(color: MdColors.of(context).textMuted),
        ),
        const SizedBox(height: MdSpace.s4),
        Center(
          child: QrImageView(
            key: const Key('pageQr'),
            semanticsLabel: 'كود صفحتك',
            data: '$_url',
            size: 230,
            padding: const EdgeInsets.all(MdSpace.s3),
            backgroundColor: MdPalette.paper,
          ),
        ),
      ],
      actions: [
        MdButton(label: 'تمام', onPressed: () => Navigator.of(context).pop()),
      ],
    ),
  );

  Future<void> _change(PageMedia kind) async {
    final picked = await widget.pick();
    if (picked == null || !mounted) return;
    setState(() {
      _busy = kind;
      _errors.remove(kind);
    });
    String? error;
    try {
      final fit = await compute(fitPageMedia, (kind, picked));
      await widget.profile.setMedia(kind, fit, kPageMediaType);
      if (mounted) setState(() => _pictures[kind] = fit);
    } on PageMediaError catch (e) {
      error = e.message;
    } on NetworkException {
      error = 'رفع الصورة محتاج إنترنت.';
    } on ApiException catch (e) {
      error = errorMessageAr(e.code);
    } on Object {
      error = kGenericErrorAr;
    }
    if (!mounted) return;
    setState(() {
      _busy = null;
      if (error != null) _errors[kind] = error;
    });
  }

  Future<void> _remove(PageMedia kind) async {
    setState(() {
      _busy = kind;
      _errors.remove(kind);
    });
    String? error;
    try {
      await widget.profile.removeMedia(kind);
      _versions[kind] = null;
      if (mounted) setState(() => _pictures[kind] = null);
    } on NetworkException {
      error = 'محتاجة إنترنت.';
    } on Object {
      error = kGenericErrorAr;
    }
    if (!mounted) return;
    setState(() {
      _busy = null;
      if (error != null) _errors[kind] = error;
    });
  }

  Future<void> _poster(PdfOut out) async {
    setState(() => _printing = out);
    final p = _row!;
    try {
      final pdf = await buildPagePoster(
        PagePoster(
          name: TeacherCopy(p).titleWithName,
          subject: teacherOfAr(p),
          grades: [
            for (final g in p.gradesTaught) EgyptDefaults.gradeSpoken(g),
          ],
          address: _address,
          canRegister: p.registrationOpen,
          accent: pageAccent(p),
          logo: _pictures[PageMedia.logo],
          phone: p.contactPhone,
        ),
      );
      await out(pdf, 'mudarris-page');
    } on Object {
      if (mounted) _say('مقدرناش نجهّز البوستر. جرّب تاني.');
    } finally {
      if (mounted) setState(() => _printing = null);
    }
  }

  @override
  Widget build(BuildContext context) => SettingsScaffold(
    title: 'صفحتك',
    section: MdSection.message,
    child: _row == null
        ? const Center(child: CircularProgressIndicator())
        : ListView(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 28),
            children: _content(context, _row!),
          ),
  );

  List<Widget> _content(BuildContext context, TeacherProfileRow p) {
    final c = MdColors.of(context);
    final muted = MdType.bodyS.copyWith(color: c.textMuted);
    Widget title(String t) => Padding(
      padding: const EdgeInsetsDirectional.only(top: 24, bottom: 10),
      child: SectionTitle(t),
    );
    return [
      PagePreview(
        profile: p,
        logo: _pictures[PageMedia.logo],
        cover: _pictures[PageMedia.cover],
      ),
      const SizedBox(height: 12),
      if (_slug != null) ...[
        Row(
          children: [
            Expanded(
              child: Text(
                _address,
                key: const Key('pageAddress'),
                textDirection: TextDirection.ltr,
                textAlign: TextAlign.end,
                style: MdType.bodyStrong.copyWith(color: c.text),
              ),
            ),
            IconButton(
              key: const Key('copyPage'),
              tooltip: 'انسخ الرابط',
              icon: const Icon(Icons.copy_rounded, size: 20),
              onPressed: _copy,
            ),
          ],
        ),
        const SizedBox(height: 4),
        MdButton(
          key: const Key('sendPage'),
          label: 'ابعت صفحتك على واتساب',
          icon: Icons.send_rounded,
          expand: true,
          onPressed: _send,
        ),
        const SizedBox(height: 10),
        Row(
          spacing: 10,
          children: [
            Expanded(
              child: MdButton(
                key: const Key('showPageCode'),
                label: 'كود يتصوّر',
                icon: Icons.qr_code_2_rounded,
                kind: MdButtonKind.secondary,
                expand: true,
                onPressed: _showCode,
              ),
            ),
            Expanded(
              child: MdButton(
                key: const Key('openPage'),
                label: 'افتحها',
                icon: Icons.open_in_new_rounded,
                kind: MdButtonKind.secondary,
                expand: true,
                onPressed: () => _open(_url),
              ),
            ),
          ],
        ),
      ] else if (_slugAsked)
        Text(
          'افتح النت عشان نجيب رابط صفحتك.',
          key: const Key('pageOffline'),
          style: muted,
        ),
      title('لونك'),
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final a in kAccentNames.keys)
            _Swatch(
              key: Key('accent:${a.name}'),
              accent: a,
              name: kAccentNames[a]!,
              selected: pageAccent(p) == a,
              onTap: () => _patch({'accent': a.name}),
            ),
        ],
      ),
      const SizedBox(height: 8),
      Text('نفس اللون في تطبيق العائلة وعلى بطاقات الطلاب.', style: muted),
      title('الصور'),
      MdListGroup(
        children: [
          _picture(
            context,
            PageMedia.logo,
            'اللوجو أو صورتك',
            'على صفحتك، وفي تطبيق العائلة، وعلى البطاقات',
          ),
          _picture(context, PageMedia.cover, 'الغلاف', 'صورة عرضية فوق الصفحة'),
        ],
      ),
      title('اللي مكتوب فيها'),
      MdListGroup(
        children: [
          MdListRow(
            key: const Key('pageWords'),
            title: 'الكلام ورقم التواصل',
            subtitle: 'جملة تحت اسمك، ونبذة عنك، ورقمك',
            leading: const MdIconTile(
              Icons.edit_note_rounded,
              section: MdSection.message,
            ),
            trailing: const Icon(Icons.chevron_right_rounded, size: 20),
            onTap: () => widget.onOpen(kPageWordsRoute),
          ),
          MdListRow(
            key: const Key('pageLinks'),
            title: 'الرابط وحساباتك',
            subtitle: 'يوتيوب وفيسبوك وغيرهم',
            leading: const MdIconTile(Icons.link, section: MdSection.message),
            trailing: const Icon(Icons.chevron_right_rounded, size: 20),
            onTap: () => widget.onOpen(kPageLinksRoute),
          ),
          _switch(
            'registrationOpen',
            'التسجيل مفتوح',
            'ولي الأمر يطلب التسجيل من الصفحة',
            p.registrationOpen,
          ),
          _switch(
            'pageShowSchedule',
            'مواعيد المجموعات',
            'اللي بيدوّر يشوف المعاد المناسب ليه',
            p.pageShowSchedule,
          ),
        ],
      ),
      if (_slug != null) ...[
        title('بوستر تعلّقه'),
        MdCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                p.registrationOpen
                    ? 'ورقة A4 باسمك وبلونك وعليها كود: ولي الأمر يصوّره ويسجّل ابنه وهو واقف.'
                    : 'ورقة A4 باسمك وبلونك وعليها كود يفتح صفحتك.',
                style: MdType.body.copyWith(color: c.text),
              ),
              const SizedBox(height: 14),
              Row(
                spacing: 10,
                children: [
                  Expanded(
                    child: MdButton(
                      key: const Key('printPoster'),
                      label: 'اطبع',
                      icon: Icons.print_outlined,
                      expand: true,
                      loading: _printing == widget.print,
                      onPressed: _printing == null
                          ? () => _poster(widget.print)
                          : null,
                    ),
                  ),
                  Expanded(
                    child: MdButton(
                      key: const Key('sharePoster'),
                      label: 'ابعت PDF',
                      icon: Icons.ios_share_rounded,
                      kind: MdButtonKind.secondary,
                      expand: true,
                      loading: _printing == widget.share,
                      onPressed: _printing == null
                          ? () => _poster(widget.share)
                          : null,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    ];
  }

  Widget _switch(String field, String title, String note, bool value) =>
      MdListRow(
        key: Key(field),
        title: title,
        subtitle: note,
        trailing: Switch(value: value, onChanged: (v) => _patch({field: v})),
        onTap: () => _patch({field: !value}),
      );

  Widget _picture(
    BuildContext context,
    PageMedia kind,
    String title,
    String note,
  ) {
    final c = MdColors.of(context);
    final bytes = _pictures[kind];
    final has = bytes != null || _versions[kind] != null;
    return MdListRow(
      key: Key('picture:${kind.name}'),
      title: title,
      subtitle: _errors[kind] ?? note,
      leading: Container(
        width: 52,
        height: 52,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: c.surfaceSunken,
          borderRadius: BorderRadius.circular(MdRadius.md),
        ),
        child: bytes == null
            ? Icon(Icons.add_photo_alternate_outlined, color: c.textMuted)
            : Image.memory(bytes, fit: BoxFit.cover),
      ),
      trailing: _busy == kind
          ? const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            )
          : has
          ? IconButton(
              key: Key('remove:${kind.name}'),
              tooltip: 'شيل الصورة',
              icon: const Icon(Icons.delete_outline),
              onPressed: _busy == null ? () => _remove(kind) : null,
            )
          : const Icon(Icons.chevron_right_rounded, size: 20),
      onTap: _busy == null ? () => _change(kind) : null,
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({
    super.key,
    required this.accent,
    required this.name,
    required this.selected,
    required this.onTap,
  });

  final MdAccent accent;
  final String name;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    label: name,
    excludeSemantics: true,
    child: Tooltip(
      message: name,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: selected ? null : onTap,
        child: AnimatedContainer(
          duration: mdDuration(context, MdMotion.base),
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            color: accent.color,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: selected
                  ? MdColors.of(context).text
                  : MdColors.of(context).hairline,
              width: selected ? 3 : 1,
            ),
          ),
          child: selected ? Icon(Icons.check_rounded, color: accent.on) : null,
        ),
      ),
    ),
  );
}
