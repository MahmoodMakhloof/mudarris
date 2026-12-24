import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../core/md_confirm.dart';
import '../../data/repos/profile_repository.dart';
import 'settings_widgets.dart';

const kSlugTaken = 'الرابط ده مستخدم';
const kSlugInvalid = 'الرابط ده محجوز أو ماينفعش';
const kSlugOffline = 'تغيير الرابط محتاج إنترنت';
const kLinkInvalid = 'الرابط ده مش صحيح';

/// The platforms a teacher can link, in display order.
const Map<LinkPlatform, String> kPlatformLabels = {
  LinkPlatform.website: 'الموقع',
  LinkPlatform.youtube: 'يوتيوب',
  LinkPlatform.facebook: 'فيسبوك',
  LinkPlatform.tiktok: 'تيك توك',
  LinkPlatform.instagram: 'إنستجرام',
  LinkPlatform.telegram: 'تيليجرام',
  LinkPlatform.x: 'إكس',
  LinkPlatform.whatsapp: 'واتساب (الرقم أو الرابط)',
};

final _slugRe = RegExp(r'^[a-z0-9][a-z0-9-]{1,30}[a-z0-9]$');

/// What a teacher types for a link, as the link that is saved: `facebook.com/x` gets its `https://`, and a mobile number
/// under واتساب becomes a chat link. Null when it cannot be one.
String? linkFrom(LinkPlatform p, String typed) {
  var t = typed.trim();
  if (p == LinkPlatform.whatsapp) {
    final phone = canonicalPhone(t);
    if (phone != null) return 'https://wa.me/2$phone';
  }
  t = t.replaceFirst(RegExp('^http://', caseSensitive: false), 'https://');
  if (!t.contains('://')) t = 'https://$t';
  final uri = Uri.tryParse(t);
  final ok =
      uri != null &&
      uri.isScheme('https') &&
      RegExp(r'^[^\s.]+(\.[^\s.]+)+$').hasMatch(uri.host) &&
      !t.contains(' ') &&
      t.length <= 500;
  return ok ? t : null;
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
  bool _saving = false;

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
        setState(() => _slugNote = 'افتح النت عشان تشوف الرابط الحالي');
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
    final ok = await showMdConfirm(
      context,
      title: 'تغيير رابط صفحتك',
      body:
          'الرابط الجديد: mudarris.online/$slug\n'
          'الرابط القديم هيفضل يحوّل للرابط الجديد لمدة 90 يوم.',
      confirmLabel: 'تأكيد التغيير',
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

  /// Every link at once: what was typed is saved, what was emptied is removed.
  Future<void> _saveLinks() async {
    final set = <LinkPlatform, String>{};
    final removed = <LinkPlatform>[];
    _errors.clear();
    for (final p in kPlatformLabels.keys) {
      final typed = _urls[p]!.text.trim();
      if (typed.isEmpty) {
        if (_saved.containsKey(p)) removed.add(p);
        continue;
      }
      final url = linkFrom(p, typed);
      if (url == null) {
        _errors[p] = kLinkInvalid;
      } else if (url != _saved[p]) {
        set[p] = url;
      }
    }
    if (_errors.isNotEmpty) {
      setState(() {});
      return;
    }
    if (set.isEmpty && removed.isEmpty) {
      setState(() {});
      noChangesFeedback(context);
      return;
    }
    setState(() => _saving = true);
    try {
      for (final e in set.entries) {
        await widget.profile.setLink(e.key.wire, e.value);
        _urls[e.key]!.text = e.value;
      }
      for (final p in removed) {
        await widget.profile.deleteLink(p.wire);
      }
      if (mounted) savedFeedback(context, pop: false);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return SettingsScaffold(
      title: 'الرابط وحساباتك',
      section: MdSection.message,
      child: FormList(
        children: [
          const SectionTitle('رابط صفحتك'),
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
          const SectionTitle('حساباتك'),
          for (final e in kPlatformLabels.entries)
            MdTextField(
              key: Key('link_${e.key.wire}'),
              label: e.value,
              controller: _urls[e.key],
              error: _errors[e.key],
              textDirection: TextDirection.ltr,
              keyboardType: TextInputType.url,
            ),
          MdButton(
            key: const Key('saveLinks'),
            label: 'حفظ الروابط',
            loading: _saving,
            onPressed: _saving ? null : _saveLinks,
            expand: true,
          ),
        ],
      ),
    );
  }
}
