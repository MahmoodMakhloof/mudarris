import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:mudarris_design/mudarris_design.dart';

/// A version of this app newer than the one that runs.
@immutable
class AppUpdate {
  const AppUpdate({required this.version, required this.required});

  /// As people read it: `1.0.1`.
  final String version;

  /// The running version must not stay in use (`minBuild`, apps/min-build.json).
  final bool required;

  @override
  bool operator ==(Object other) =>
      other is AppUpdate &&
      other.version == version &&
      other.required == required;

  @override
  int get hashCode => Object.hash(version, required);
}

/// Looks at the list of the newest apps, the one the download page shows too
/// (`/downloads/manifest.json`, made by apps/tool/make_manifest.sh). An app that
/// came from the site has no store to tell its user that a new one is out.
///
/// It is quiet about everything that goes wrong: offline, no list yet or an
/// unreadable one is the same as nothing new.
class AppUpdates extends ChangeNotifier {
  AppUpdates({
    required this.app,
    required this.build,
    required this.site,
    http.Client? client,
    DateTime Function()? now,
  }) : _client = client ?? http.Client(),
       _now = now ?? DateTime.now;

  /// `teacher` or `family`, as in the list.
  final String app;

  /// The number this build was made with; 0 (a development build) never looks.
  final int build;

  /// Any address on the website; only its origin is used.
  final Uri site;

  final http.Client _client;
  final DateTime Function() _now;
  DateTime? _checkedAt;
  AppUpdate? _available;
  bool _later = false;

  static const _again = Duration(hours: 12);
  static const _timeout = Duration(seconds: 15);
  static final _version = RegExp(r'^\d{1,4}(\.\d{1,4}){1,3}$');

  /// What to offer now: null when there is nothing newer, or when the user said
  /// «later» to a version that is not required.
  AppUpdate? get offer {
    final u = _available;
    return u == null || (_later && !u.required) ? null : u;
  }

  Uri get downloadPage => Uri.parse('${site.origin}/download');

  /// For tests of the pages that show the notice.
  @visibleForTesting
  void offerForTest(AppUpdate update) {
    _available = update;
    notifyListeners();
  }

  /// Reads the list, at most twice a day. Never throws.
  Future<void> check() async {
    if (build <= 0) return;
    final before = _checkedAt;
    if (before != null && _now().difference(before) < _again) return;
    _checkedAt = _now();
    try {
      final r = await _client
          .get(Uri.parse('${site.origin}/downloads/manifest.json'))
          .timeout(_timeout);
      if (r.statusCode != 200) throw const FormatException();
      final all = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
      final mine = all[app] as Map<String, dynamic>;
      final version = mine['version'] as String;
      if (!_version.hasMatch(version)) throw const FormatException();
      final next = (mine['build'] as int) > build
          ? AppUpdate(
              version: version,
              required: (mine['minBuild'] as int? ?? 0) > build,
            )
          : null;
      if (next == _available) return;
      _available = next;
      _later = false;
      notifyListeners();
    } on Object {
      // The next time the app comes to the front is soon enough.
      _checkedAt = before;
    }
  }

  void later() {
    _later = true;
    notifyListeners();
  }
}

/// Above the whole app: looks when it opens and when it comes back to the front,
/// and lets [AppUpdateNotice] below it show what was found.
class AppUpdateScope extends StatefulWidget {
  const AppUpdateScope({
    super.key,
    required this.updates,
    required this.open,
    required this.child,
  });

  final AppUpdates updates;

  /// Opens the download page in the browser.
  final void Function(Uri page) open;
  final Widget child;

  @override
  State<AppUpdateScope> createState() => _AppUpdateScopeState();
}

class _AppUpdateScopeState extends State<AppUpdateScope>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(widget.updates.check());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(widget.updates.check());
  }

  @override
  Widget build(BuildContext context) => _Updates(
    notifier: widget.updates,
    open: widget.open,
    child: widget.child,
  );
}

class _Updates extends InheritedNotifier<AppUpdates> {
  const _Updates({
    required super.notifier,
    required this.open,
    required super.child,
  });

  final void Function(Uri page) open;
}

/// A card on the home page while a newer version is out: «later» closes it,
/// unless the running version must not stay in use. Nothing without an
/// [AppUpdateScope] above it.
class AppUpdateNotice extends StatelessWidget {
  const AppUpdateNotice({super.key, this.padding = EdgeInsets.zero});

  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_Updates>();
    final updates = scope?.notifier;
    final update = updates?.offer;
    if (scope == null || updates == null || update == null) {
      return const SizedBox.shrink();
    }
    final c = MdColors.of(context);
    final tone = update.required ? c.warn : c.text;
    return Padding(
      padding: padding,
      child: MdCard(
        key: const Key('appUpdate'),
        padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 8, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.system_update_outlined, color: tone),
                const SizedBox(width: MdSpace.s3),
                Expanded(
                  child: Text(
                    update.required
                        ? 'النسخة دي قديمة ولازم تتحدّث'
                        : 'فيه نسخة جديدة من التطبيق',
                    style: MdType.titleM.copyWith(color: tone, height: 1.3),
                  ),
                ),
                if (update.required)
                  const SizedBox(width: 8, height: 48)
                else
                  IconButton(
                    key: const Key('appUpdateLater'),
                    tooltip: 'بعدين',
                    onPressed: updates.later,
                    icon: Icon(Icons.close, color: c.textMuted),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: Text(
                'النسخة ${update.version}. بياناتك هتفضل زي ما هي.',
                style: MdType.body.copyWith(color: c.textMuted),
              ),
            ),
            const SizedBox(height: MdSpace.s3),
            MdButton(
              key: const Key('appUpdateOpen'),
              label: 'حدّث التطبيق',
              icon: Icons.download_outlined,
              dense: true,
              onPressed: () => scope.open(updates.downloadPage),
            ),
          ],
        ),
      ),
    );
  }
}
