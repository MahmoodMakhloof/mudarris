import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';

import '../../data/family_read_repository.dart';

class HomeState {
  const HomeState({
    this.parent,
    this.student,
    this.fetchedAt,
    this.refreshing = false,
    this.error,
    this.loaded = false,
    this.rechecking = false,
  });

  final ParentHome? parent;
  final StudentHome? student;
  final DateTime? fetchedAt;
  final bool refreshing;
  final FamilyReadError? error;

  /// The first answer (cache or network outcome) has arrived.
  final bool loaded;

  /// A body did not decode and the scope re-check is in flight.
  final bool rechecking;

  bool get hasData => parent != null || student != null;
}

/// `GET /family/home` for one entry. Cache first, refreshed on the way; the
/// view is chosen by the entry's stored [scope].
///
/// A body that does not decode as that scope means the code may have been
/// re-issued with the other one: [recheckScope] (the shell's `/family/me`
/// follow-up) runs once, then the home is fetched again. The key is never
/// dropped here (P4-15d).
class HomeCubit extends Cubit<HomeState> {
  HomeCubit({
    required FamilyReadRepository reads,
    required String entryId,
    required FamilyScope scope,
    required Future<bool> Function(String entryId) recheckScope,
  }) : _reads = reads,
       _entryId = entryId,
       _scope = scope,
       _recheck = recheckScope,
       super(const HomeState()) {
    _sub = _watch();
  }

  static const path = '/family/home';

  final FamilyReadRepository _reads;
  final String _entryId;
  final FamilyScope _scope;
  final Future<bool> Function(String entryId) _recheck;
  StreamSubscription<Cached<Object>>? _sub;
  bool _rechecked = false;
  bool _rechecking = false;

  StreamSubscription<Cached<Object>> _watch() {
    // Fail closed: only an explicit parent scope decodes the parent body.
    final Object Function(Map<String, dynamic>) decode =
        _scope == FamilyScope.parent
        ? ParentHome.fromJson
        : StudentHome.fromJson;
    return _reads.watch<Object>(_entryId, path, decode).listen(_onCached);
  }

  void _onCached(Cached<Object> c) {
    if (isClosed) return;
    final d = c.data;
    if (d != null) _rechecked = false;
    emit(
      HomeState(
        parent: d is ParentHome ? d : null,
        student: d is StudentHome ? d : null,
        fetchedAt: c.fetchedAt,
        refreshing: c.refreshing,
        error: c.error,
        loaded: true,
        rechecking: _rechecking,
      ),
    );
    if (d == null &&
        c.error?.kind == FamilyReadErrorKind.decode &&
        !_rechecked) {
      _rechecked = true;
      unawaited(_followScope());
    }
  }

  Future<void> _followScope() async {
    _rechecking = true;
    if (!isClosed) emit(_copy(rechecking: true));
    final bool changed;
    try {
      changed = await _recheck(_entryId);
    } finally {
      _rechecking = false;
    }
    if (!changed) {
      if (!isClosed) emit(_copy(rechecking: false));
      return;
    }
    // The cache of this entry was cleared with the scope; fetch the home for
    // the new one now (the repository coalesces with a refresh in flight).
    try {
      await _reads.refresh(_entryId, path, force: true);
    } on Object {
      // Surfaced through the watch.
    }
  }

  HomeState _copy({required bool rechecking}) => HomeState(
    parent: state.parent,
    student: state.student,
    fetchedAt: state.fetchedAt,
    refreshing: state.refreshing,
    error: state.error,
    loaded: state.loaded,
    rechecking: rechecking,
  );

  /// Pull to refresh: bypasses the 10 s coalescing.
  Future<void> refresh() =>
      _reads.refresh(_entryId, path, force: true).catchError((Object _) {});

  @override
  Future<void> close() async {
    await _sub?.cancel();
    return super.close();
  }
}
