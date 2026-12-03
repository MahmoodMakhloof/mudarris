import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';

import '../../data/child_groups.dart';
import '../../data/family_read_repository.dart';
import '../../data/keyring_store.dart';

/// Which tab the shell shows. Money exists only in parent mode.
enum ShellTab { home, attendance, homework, accounts, exams, examNow }

/// Tabs per mode. Fail closed: anything but a parent key gets student tabs,
/// which carry no money tab.
List<ShellTab> tabsFor(FamilyScope scope) => scope == FamilyScope.parent
    ? const [
        ShellTab.home,
        ShellTab.attendance,
        ShellTab.homework,
        ShellTab.accounts,
        ShellTab.exams,
      ]
    : const [
        ShellTab.home,
        ShellTab.attendance,
        ShellTab.homework,
        ShellTab.exams,
        ShellTab.examNow,
      ];

class ShellState {
  const ShellState({
    this.loaded = false,
    this.groups = const [],
    this.selectedGroupId,
    this.entryByGroup = const {},
    this.brands = const {},
  });

  final bool loaded;
  final List<ChildGroup> groups;
  final String? selectedGroupId;

  /// The entry chosen inside each group (absent: the default).
  final Map<String, String> entryByGroup;

  /// Teacher brand by entry id, from `GET /family/teacher`.
  final Map<String, TeacherBrand> brands;

  ChildGroup? get group {
    for (final g in groups) {
      if (g.groupId == selectedGroupId) return g;
    }
    return null;
  }

  /// The chosen entry; default is a parent entry when the group has one.
  KeyEntry? get entry {
    final g = group;
    if (g == null || g.entries.isEmpty) return null;
    final chosen = entryByGroup[g.groupId];
    for (final e in g.entries) {
      if (e.entryId == chosen) return e;
    }
    for (final e in g.entries) {
      if (e.scope == FamilyScope.parent) return e;
    }
    return g.entries.first;
  }

  /// The mode of the selected entry.
  FamilyScope get mode => entry?.scope ?? FamilyScope.student;

  TeacherBrand? get brand {
    final e = entry;
    return e == null ? null : brands[e.entryId];
  }

  ShellState copyWith({
    bool? loaded,
    List<ChildGroup>? groups,
    String? selectedGroupId,
    Map<String, String>? entryByGroup,
    Map<String, TeacherBrand>? brands,
  }) => ShellState(
    loaded: loaded ?? this.loaded,
    groups: groups ?? this.groups,
    selectedGroupId: selectedGroupId ?? this.selectedGroupId,
    entryByGroup: entryByGroup ?? this.entryByGroup,
    brands: brands ?? this.brands,
  );
}

/// Children, the selected entry (which decides the mode) and its teacher brand.
class ShellCubit extends Cubit<ShellState> {
  ShellCubit({
    required ChildGroups groups,
    required KeyringStore keyring,
    required FamilyReadRepository reads,
    required FamilyApi api,
  }) : _groups = groups,
       _keyring = keyring,
       _reads = reads,
       _api = api,
       super(const ShellState()) {
    _droppedSub = _reads.dropped.listen((_) => unawaited(load()));
  }

  final ChildGroups _groups;
  final KeyringStore _keyring;
  final FamilyReadRepository _reads;
  final FamilyApi _api;
  StreamSubscription<KeyDropped>? _droppedSub;
  StreamSubscription<Cached<TeacherBrand>>? _brandSub;
  String? _brandEntry;

  /// Loads the children and selects [groupId] (or the first child).
  Future<void> load([String? groupId]) async {
    final gs = await _groups.groups();
    if (isClosed) return;
    final want = groupId ?? state.selectedGroupId;
    final sel = gs.any((g) => g.groupId == want)
        ? want
        : (gs.isEmpty ? null : gs.first.groupId);
    emit(
      ShellState(
        loaded: true,
        groups: gs,
        selectedGroupId: sel,
        entryByGroup: state.entryByGroup,
        brands: state.brands,
      ),
    );
    _watchBrand();
  }

  void selectGroup(String groupId) {
    if (!state.groups.any((g) => g.groupId == groupId)) return;
    emit(state.copyWith(selectedGroupId: groupId));
    _watchBrand();
  }

  void selectEntry(String groupId, String entryId) {
    emit(
      state.copyWith(
        selectedGroupId: groupId,
        entryByGroup: {...state.entryByGroup, groupId: entryId},
      ),
    );
    _watchBrand();
  }

  /// The brand of the selected entry: the cache first, refreshed on the way.
  void _watchBrand() {
    final e = state.entry;
    if (e?.entryId == _brandEntry) return;
    unawaited(_brandSub?.cancel());
    _brandSub = null;
    _brandEntry = e?.entryId;
    if (e == null) return;
    _brandSub = _reads
        .watch<TeacherBrand>(
          e.entryId,
          '/family/teacher',
          TeacherBrand.fromJson,
        )
        .listen((c) {
          final b = c.data;
          if (b == null || isClosed) return;
          emit(state.copyWith(brands: {...state.brands, e.entryId: b}));
        });
  }

  /// Rename only changes the display name: it never marks the group manual.
  Future<void> rename(String groupId, String name) async {
    final n = name.trim();
    if (n.isEmpty) return;
    await _groups.rename(groupId, n);
    await load();
  }

  /// Moves every entry of [other] into [groupId].
  Future<void> merge(String groupId, String other) async {
    await _groups.merge(groupId, other);
    await load();
  }

  /// Gives [entryId] its own child.
  Future<void> split(String entryId) async {
    await _groups.split(entryId);
    await load();
  }

  /// A family body that no longer decodes may mean the code was re-issued with
  /// the other scope: ask `/family/me` once and follow it (P4-15d). Never drops
  /// the key. Returns true when the stored scope changed.
  Future<bool> recheckScope(String entryId) async {
    final entry = await _keyring.byId(entryId);
    if (entry == null) return false;
    try {
      final token = await _keyring.token(entryId);
      if (token == null) return false;
      final r = await _api.get(token, '/family/me');
      final scope = FamilyScope.decode(r.body?['scope']);
      if (scope == entry.scope || scope == FamilyScope.unknown) return false;
      final changed = await _keyring.updateScope(entryId, scope);
      if (changed) await load();
      return changed;
    } on Object {
      return false;
    }
  }

  @override
  Future<void> close() async {
    await _droppedSub?.cancel();
    await _brandSub?.cancel();
    return super.close();
  }
}
