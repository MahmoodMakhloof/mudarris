import 'package:flutter/widgets.dart';

import 'family_read_repository.dart';
import 'keyring_store.dart';

/// What the user is looking at: the selected child group and the routes (such as
/// `/family/home`) that its visible screens read. Screens register on show and
/// unregister on dispose.
class VisibleRoutes {
  String? groupId;
  final Map<String, Map<String, String>?> _routes = {};

  void show(String path, [Map<String, String>? query]) => _routes[path] = query;
  void hide(String path) => _routes.remove(path);

  Map<String, Map<String, String>?> get routes => Map.of(_routes);
}

/// On resume, refreshes the visible routes of the selected group's keys. The
/// repository coalesces and applies its 10 s rule, so a quick resume is free.
class AppLifecycleRefresher with WidgetsBindingObserver {
  AppLifecycleRefresher(this._repo, this._keyring, this._visible);

  final FamilyReadRepository _repo;
  final KeyringStore _keyring;
  final VisibleRoutes _visible;

  void attach() => WidgetsBinding.instance.addObserver(this);
  void detach() => WidgetsBinding.instance.removeObserver(this);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) refreshVisible();
  }

  Future<void> refreshVisible() async {
    final gid = _visible.groupId;
    if (gid == null) return;
    final routes = _visible.routes;
    final entries = (await _keyring.entries()).where((e) => e.groupId == gid);
    await Future.wait([
      for (final e in entries)
        for (final r in routes.entries)
          _repo
              .refresh(e.entryId, r.key, query: r.value)
              .catchError((Object _) {}),
    ]);
  }
}
