import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../app/di.dart';
import '../../app/teacher_theme.dart';
import '../../core/async_body.dart';
import '../../core/honorific.dart';
import '../../core/labels.dart';
import '../../core/url_opener.dart';
import '../../data/child_groups.dart';
import '../../data/family_read_repository.dart';
import '../../data/keyring_store.dart';
import '../money/contact.dart';
import 'invite_teacher_button.dart';
import 'teacher_cubit.dart';

/// Extra passed by the shell when it pushes the teacher route: which key to
/// read with, the shell's scope re-check and the colour to open in.
class TeacherArgs {
  const TeacherArgs(this.entryId, this.recheckScope, {this.accent});
  final String entryId;
  final Future<bool> Function(String entryId) recheckScope;
  final MdAccent? accent;
}

/// The icon of a link platform; an unknown platform gets a generic link icon.
IconData linkIcon(FamilyLinkPlatform p) => switch (p) {
  FamilyLinkPlatform.website => Icons.language_rounded,
  FamilyLinkPlatform.youtube => Icons.smart_display_rounded,
  FamilyLinkPlatform.facebook => Icons.facebook_rounded,
  FamilyLinkPlatform.tiktok => Icons.tiktok_rounded,
  FamilyLinkPlatform.instagram => Icons.camera_alt_rounded,
  FamilyLinkPlatform.telegram => Icons.telegram_rounded,
  FamilyLinkPlatform.x => Icons.alternate_email_rounded,
  FamilyLinkPlatform.whatsapp => Icons.chat_rounded,
  FamilyLinkPlatform.unknown => Icons.link_rounded,
};

String linkLabel(FamilyLinkPlatform p) => switch (p) {
  FamilyLinkPlatform.website => 'الموقع',
  FamilyLinkPlatform.youtube => 'يوتيوب',
  FamilyLinkPlatform.facebook => 'فيسبوك',
  FamilyLinkPlatform.tiktok => 'تيك توك',
  FamilyLinkPlatform.instagram => 'إنستجرام',
  FamilyLinkPlatform.telegram => 'تيليجرام',
  FamilyLinkPlatform.x => 'X',
  FamilyLinkPlatform.whatsapp => 'واتساب',
  FamilyLinkPlatform.unknown => linkGeneric,
};

final _httpUrl = RegExp(r'^https?://', caseSensitive: false);

/// `/child/:groupId/teacher`: finds the entry (the one the shell passed, else
/// the group's parent entry, else its first), then shows the page.
class TeacherRoute extends StatefulWidget {
  const TeacherRoute({super.key, required this.groupId, this.args});
  final String groupId;
  final TeacherArgs? args;

  @override
  State<TeacherRoute> createState() => _TeacherRouteState();
}

class _TeacherRouteState extends State<TeacherRoute> {
  late final Future<KeyEntry?> _entryFuture = _entry();

  Future<KeyEntry?> _entry() async {
    try {
      final a = widget.args;
      if (a != null) return await getIt<KeyringStore>().byId(a.entryId);
      final groups = await getIt<ChildGroups>().groups();
      final entries = groups
          .where((g) => g.groupId == widget.groupId)
          .expand((g) => g.entries)
          .toList();
      for (final e in entries) {
        if (e.scope == FamilyScope.parent) return e;
      }
      return entries.isEmpty ? null : entries.first;
    } on Object {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<KeyEntry?>(
    future: _entryFuture,
    builder: (context, snap) {
      final e = snap.data;
      if (e == null) {
        return Scaffold(
          appBar: _bar(widget.args?.accent),
          body: snap.connectionState == ConnectionState.done
              ? const Center(child: Text(homeLoadFailed))
              : const Center(child: CircularProgressIndicator()),
        );
      }
      return TeacherPage(
        key: ValueKey('teacher/${e.entryId}/${e.scope.wire}'),
        entry: e,
        recheckScope: widget.args?.recheckScope ?? (_) async => false,
        accent: widget.args?.accent,
      );
    },
  );
}

MdAppBar _bar(MdAccent? accent) => MdAppBar(
  title: teacherPageTitle,
  section: MdSection.home,
  color: accent?.color,
  on: accent?.on ?? MdAccent.green.on,
);

/// The teacher's profile: avatar, title and name, slogan, bio, subjects,
/// grades, contact and links. Both scopes see it.
class TeacherPage extends StatefulWidget {
  const TeacherPage({
    super.key,
    required this.entry,
    required this.recheckScope,
    this.accent,
  });
  final KeyEntry entry;
  final Future<bool> Function(String entryId) recheckScope;

  /// The teacher's colour while their profile loads.
  final MdAccent? accent;

  @override
  State<TeacherPage> createState() => _TeacherPageState();
}

class _TeacherPageState extends State<TeacherPage> {
  late final TeacherCubit _cubit;

  @override
  void initState() {
    super.initState();
    _cubit = TeacherCubit(
      reads: getIt<FamilyReadRepository>(),
      entryId: widget.entry.entryId,
      recheckScope: widget.recheckScope,
    );
  }

  @override
  void dispose() {
    _cubit.close();
    super.dispose();
  }

  Future<void> _open(Uri uri, String failure) async {
    final ok = await getIt<UrlOpener>().open(uri);
    if (!ok && mounted) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text(failure)));
    }
  }

  @override
  Widget build(BuildContext context) => BlocBuilder<TeacherCubit, TeacherState>(
    bloc: _cubit,
    builder: (context, s) {
      final t = s.teacher;
      final body = AsyncBody(
        data: t == null
            ? null
            : _Loaded(
                t,
                banner: s.error != null
                    ? StaleBanner(s.fetchedAt, error: homeRefreshFailed)
                    : null,
                onOpen: _open,
                inviteEntryId: widget.entry.scope == FamilyScope.parent
                    ? widget.entry.entryId
                    : null,
              ),
        loading: !s.loaded || s.refreshing || s.rechecking,
        skeletons: const [120, 96],
        onRefresh: _cubit.refresh,
      );
      // The teacher's own accent applies once the profile is known.
      final themed = t == null
          ? body
          : Theme(
              data: teacherTheme(Theme.of(context).brightness, t),
              child: body,
            );
      return Scaffold(
        appBar: _bar(t == null ? widget.accent : teacherAccent(t)),
        body: themed,
      );
    },
  );
}

class _Loaded extends StatelessWidget {
  const _Loaded(
    this.t, {
    required this.onOpen,
    this.banner,
    this.inviteEntryId,
  });
  final TeacherBrand t;
  final Widget? banner;

  /// Set for a parent-scope entry only: a student device never recruits teachers.
  final String? inviteEntryId;
  final Future<void> Function(Uri uri, String failure) onOpen;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final slogan = t.slogan?.trim();
    final bio = t.bio?.trim();
    final phone = t.contactPhone;
    final wa = waMeUrl(phone);
    final digits = phone?.replaceAll(RegExp(r'[^0-9+]'), '') ?? '';
    // Parsed once here: a malformed link is hidden, never parsed on tap.
    final links = <(TeacherLink, Uri)>[
      for (final l in t.links)
        if (_httpUrl.hasMatch(l.url))
          if (Uri.tryParse(l.url) case final uri? when uri.host.isNotEmpty)
            (l, uri),
    ];
    final waUri = wa == null ? null : Uri.tryParse(wa);
    Widget heading(String text) => Padding(
      padding: const EdgeInsetsDirectional.only(
        top: MdSpace.s4,
        bottom: MdSpace.s2,
      ),
      child: Text(text, style: MdType.bodyStrong.copyWith(color: c.text)),
    );
    Widget chips(List<String> items) => Wrap(
      spacing: MdSpace.s2,
      runSpacing: MdSpace.s2,
      children: [for (final i in items) MdPill(label: i)],
    );
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      children: [
        TeacherBand(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 22),
          child: Builder(
            builder: (context) {
              final on = MdColors.of(context).text;
              return Column(
                children: [
                  TeacherAvatar(t, size: 92, onBand: true),
                  const SizedBox(height: MdSpace.s3),
                  Text(
                    '${honorificTitle(t.honorific, t.gender)} ${t.displayName}',
                    key: const Key('teacher-title'),
                    textAlign: TextAlign.center,
                    style: MdType.headline.copyWith(color: on),
                  ),
                  if (slogan != null && slogan.isNotEmpty)
                    Text(
                      slogan,
                      key: const Key('teacher-slogan'),
                      textAlign: TextAlign.center,
                      style: MdType.body.copyWith(color: on),
                    ),
                  if (waUri != null || digits.isNotEmpty) ...[
                    const SizedBox(height: MdSpace.s4),
                    Row(
                      children: [
                        if (waUri != null)
                          Expanded(
                            child: MdButton(
                              key: const Key('teacher-whatsapp'),
                              label: teacherContactWhatsapp,
                              onPressed: () =>
                                  onOpen(waUri, teacherWhatsappFailed),
                            ),
                          ),
                        if (waUri != null && digits.isNotEmpty)
                          const SizedBox(width: MdSpace.s3),
                        if (digits.isNotEmpty)
                          Expanded(
                            child: MdButton(
                              key: const Key('teacher-call'),
                              label: teacherContactCall,
                              kind: MdButtonKind.secondary,
                              onPressed: () => onOpen(
                                Uri(scheme: 'tel', path: digits),
                                teacherLinkFailed,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.all(MdSpace.s4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ?banner,
              if (bio != null && bio.isNotEmpty) ...[
                const SizedBox(height: MdSpace.s3),
                MdCard(
                  child: Text(
                    bio,
                    key: const Key('teacher-bio'),
                    style: MdType.body.copyWith(color: c.text),
                  ),
                ),
              ],
              if (t.subjects.isNotEmpty) ...[
                heading(teacherSubjects),
                chips(t.subjects),
              ],
              if (t.gradesTaught.isNotEmpty) ...[
                heading(teacherGrades),
                chips([for (final g in t.gradesTaught) gradeLabel(g)]),
              ],
              if (inviteEntryId != null) ...[
                const SizedBox(height: MdSpace.s4),
                InviteTeacherButton(entryId: inviteEntryId!),
              ],
              if (links.isNotEmpty) ...[
                heading(teacherFollow),
                Wrap(
                  spacing: MdSpace.s2,
                  runSpacing: MdSpace.s2,
                  children: [
                    for (var i = 0; i < links.length; i++)
                      ActionChip(
                        key: Key('teacher-link-${links[i].$1.platformRaw}'),
                        avatar: Icon(linkIcon(links[i].$1.platform), size: 18),
                        label: Text(linkLabel(links[i].$1.platform)),
                        onPressed: () => onOpen(links[i].$2, teacherLinkFailed),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
