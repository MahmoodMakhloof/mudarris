import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../data/repos/profile_repository.dart';
import 'settings_widgets.dart';

const kSlugTaken = 'الرابط ده مستخدم';
const kSlugInvalid = 'الرابط ده محجوز أو غير صالح';
const kSlugOffline = 'تغيير الرابط يحتاج اتصال بالإنترنت';
const kLinkInvalid = 'اكتب رابطًا يبدأ بـ https://';

/// The platforms a teacher can link, in display order.
const Map<LinkPlatform, String> kPlatformLabels = {
  LinkPlatform.website: 'الموقع',
  LinkPlatform.youtube: 'يوتيوب',
  LinkPlatform.facebook: 'فيسبوك',
  LinkPlatform.tiktok: 'تيك توك',
  LinkPlatform.instagram: 'إنستجرام',
  LinkPlatform.telegram: 'تيليجرام',
  LinkPlatform.x: 'إكس',
  LinkPlatform.whatsapp: 'واتساب',
};

final _slugRe = RegExp(r'^[a-z0-9][a-z0-9-]{1,30}[a-z0-9]$');

bool _isHttps(String u) {
  final uri = Uri.tryParse(u);
  return RegExp(r'^https://', caseSensitive: false).hasMatch(u) &&
      uri != null &&
      uri.host.isNotEmpty &&
      u.length <= 500;
}

/// The public page address (online only) and the teacher's social links.
class LinksPage extends StatefulWidget {
  const LinksPage({super.key, required this.profile});

  final ProfileAccess profile;

  @override
  State<LinksPage> createState() => _LinksPageState();
}

class _LinksPageState extends State<LinksPage> {
  final _slug = TextEditingController();
  final _urls = {
    for (final p in kPlatformLabels.keys) p: TextEditingController(),
  };
  final _filled = <LinkPlatform>{};
  final _errors = <LinkPlatform, String?>{};
  Map<LinkPlatform, String> _saved = {};
  StreamSubscription<List<TeacherLinkRow>>? _sub;
  String? _currentSlug;
  String? _slugError;
  String? _slugNote;
  bool _slugBusy = false;

  @override
  void initState() {
    super.initState();
    _sub = widget.profile.watchLinks().listen((links) {
      if (!mounted) return;
      setState(() {
        _saved = {for (final l in links) l.platform: l.url};
        for (final l in links) {
          if (_filled.add(l.platform)) _urls[l.platform]?.text = l.url;
        }
      });
    }, onError: (Object _) {});
    _loadSlug();
  }

  Future<void> _loadSlug() async {
    try {
      final s = await widget.profile.currentSlug();
      if (!mounted) return;
      setState(() {
        _currentSlug = s;
        if (s != null) _slug.text = s;
      });
    } on Object {
      if (mounted) {
        setState(() => _slugNote = 'اتصل بالإنترنت لعرض الرابط الحالي');
      }
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _slug.dispose();
    for (final c in _urls.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _saveSlug() async {
    final slug = _slug.text.trim().toLowerCase();
    if (!_slugRe.hasMatch(slug)) {
      setState(() => _slugError = kSlugInvalid);
      return;
    }
    if (slug == _currentSlug) {
      setState(() => _slugError = null);
      noChangesFeedback(context);
      return;
    }
    setState(() => _slugError = null);
    final ok = await showMdDialog<bool>(
      context,
      title: 'تغيير الرابط العام',
      body:
          'الرابط الجديد: mudarris.online/$slug\n'
          'الرابط القديم هيفضل يحوّل للرابط الجديد لمدة 90 يوم.',
      actions: [
        MdButton(
          label: 'إلغاء',
          kind: MdButtonKind.ghost,
          onPressed: () => Navigator.of(context, rootNavigator: true).pop(false),
        ),
        MdButton(
          label: 'تأكيد التغيير',
          onPressed: () => Navigator.of(context, rootNavigator: true).pop(true),
        ),
      ],
    );
    if (ok != true || !mounted) return;
    setState(() => _slugBusy = true);
    try {
      final saved = await widget.profile.setSlug(slug);
      if (!mounted) return;
      setState(() {
        _currentSlug = saved;
        _slug.text = saved;
      });
      savedFeedback(context, pop: false);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _slugError = switch (e.code) {
            'slug_taken' => kSlugTaken,
            'validation_failed' => kSlugInvalid,
            _ => errorMessageAr(e.code),
          };
        });
      }
    } on NetworkException {
      if (mounted) setState(() => _slugError = kSlugOffline);
    } on Object {
      if (mounted) setState(() => _slugError = kGenericErrorAr);
    } finally {
      if (mounted) setState(() => _slugBusy = false);
    }
  }

  Future<void> _saveLink(LinkPlatform p) async {
    final url = _urls[p]!.text.trim();
    if (!_isHttps(url)) {
      setState(() => _errors[p] = kLinkInvalid);
      return;
    }
    setState(() => _errors[p] = null);
    await widget.profile.setLink(p.wire, url);
    if (mounted) savedFeedback(context, pop: false);
  }

  Future<void> _deleteLink(LinkPlatform p) async {
    await widget.profile.deleteLink(p.wire);
    if (!mounted) return;
    setState(() {
      _urls[p]!.clear();
      _errors[p] = null;
    });
    savedFeedback(context, pop: false);
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return SettingsScaffold(
      title: 'الروابط والرابط العام',
      child: FormList(
        children: [
          const SectionTitle('الرابط العام'),
          if (_currentSlug != null)
            Text(
              'mudarris.online/$_currentSlug',
              textDirection: TextDirection.ltr,
              style: MdType.body.copyWith(color: c.textMuted),
            ),
          if (_slugNote != null)
            Text(_slugNote!, style: MdType.bodyS.copyWith(color: c.textMuted)),
          MdTextField(
            key: const Key('slugInput'),
            label: 'الرابط (حروف إنجليزية وأرقام وشرطة)',
            controller: _slug,
            error: _slugError,
            textDirection: TextDirection.ltr,
            keyboardType: TextInputType.url,
          ),
          MdButton(
            key: const Key('saveSlug'),
            label: 'تغيير الرابط',
            kind: MdButtonKind.secondary,
            loading: _slugBusy,
            onPressed: _slugBusy ? null : _saveSlug,
            expand: true,
          ),
          const SectionTitle('روابط التواصل'),
          for (final e in kPlatformLabels.entries)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                MdTextField(
                  key: Key('link_${e.key.wire}'),
                  label: e.value,
                  controller: _urls[e.key],
                  error: _errors[e.key],
                  hint: 'https://',
                  textDirection: TextDirection.ltr,
                  keyboardType: TextInputType.url,
                ),
                const SizedBox(height: MdSpace.s2),
                Row(
                  children: [
                    Expanded(
                      child: MdButton(
                        key: Key('saveLink_${e.key.wire}'),
                        label: 'حفظ ${e.value}',
                        kind: MdButtonKind.ghost,
                        onPressed: () => _saveLink(e.key),
                      ),
                    ),
                    if (_saved.containsKey(e.key)) ...[
                      const SizedBox(width: MdSpace.s2),
                      IconButton(
                        key: Key('deleteLink_${e.key.wire}'),
                        tooltip: 'حذف',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => _deleteLink(e.key),
                      ),
                    ],
                  ],
                ),
              ],
            ),
        ],
      ),
    );
  }
}
