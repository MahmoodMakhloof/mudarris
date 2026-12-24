import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/decode_recheck.dart';
import '../../core/months.dart';
import '../../data/family_read_repository.dart';
import 'month_data.dart';

class MonthState<T extends MonthBody> {
  const MonthState({
    this.data,
    this.serverToday,
    this.fetchedAt,
    this.refreshing = false,
    this.error,
    this.loaded = false,
    this.rechecking = false,
  });

  final T? data;

  /// The server's `today`, kept while another month loads: it bounds the
  /// month buttons.
  final String? serverToday;
  final DateTime? fetchedAt;
  final bool refreshing;
  final FamilyReadError? error;
  final bool loaded;
  final bool rechecking;

  MonthState<T> copy({bool? rechecking}) => MonthState<T>(
    data: data,
    serverToday: serverToday,
    fetchedAt: fetchedAt,
    refreshing: refreshing,
    error: error,
    loaded: loaded,
    rechecking: rechecking ?? this.rechecking,
  );
}

/// One month of attendance, homework or classes. The first request carries no month
/// (the server picks its current one) unless a notification deep link asked
/// for [initialMonth]; the buttons then ask for explicit ones,
/// bounded by `2020-01` and the server month plus 2. Every month is its own
/// cache entry. A body that does not decode follows P4-15d ([DecodeRecheck]).
class MonthCubit<T extends MonthBody> extends Cubit<MonthState<T>> {
  MonthCubit({
    required FamilyReadRepository reads,
    required String entryId,
    required String path,
    required T Function(Map<String, dynamic>) decode,
    required Future<bool> Function(String entryId) recheckScope,
    String? initialMonth,
  }) : _reads = reads,
       _entryId = entryId,
       _path = path,
       _decode = decode,
       _follow = DecodeRecheck(
         reads: reads,
         entryId: entryId,
         recheck: recheckScope,
       ),
       super(MonthState<T>()) {
    _watch(initialMonth);
  }

  final FamilyReadRepository _reads;
  final String _entryId;
  final String _path;
  final T Function(Map<String, dynamic>) _decode;
  final DecodeRecheck _follow;
  StreamSubscription<Cached<T>>? _sub;
  Map<String, String>? _query;

  /// The month on screen, or the one on its way; null until the server has said which is the current one.
  String? get month => state.data?.month ?? _query?['month'];

  bool get canPrev {
    final m = month;
    return m != null && m.compareTo(minMonth) > 0;
  }

  bool get canNext {
    final m = month;
    final t = state.serverToday;
    return m != null && t != null && m.compareTo(maxMonthFor(t)) < 0;
  }

  void _watch(String? month) {
    unawaited(_sub?.cancel());
    _query = month == null ? null : {'month': month};
    _follow.rechecking = false;
    _sub = _reads
        .watch<T>(_entryId, _path, _decode, query: _query)
        .listen(_onCached);
  }

  void _onCached(Cached<T> c) {
    if (isClosed) return;
    final d = c.data;
    final follow = _follow.arm(c as Cached<Object>);
    emit(
      MonthState<T>(
        data: d,
        serverToday: d?.today ?? state.serverToday,
        fetchedAt: c.fetchedAt,
        refreshing: c.refreshing,
        error: c.error,
        loaded: true,
        rechecking: _follow.rechecking,
      ),
    );
    if (follow) {
      unawaited(
        _follow.run(_path, () {
          if (!isClosed) emit(state.copy(rechecking: false));
        }, query: _query),
      );
    }
  }

  void _go(int delta) {
    final m = month;
    if (m == null) return;
    final target = shiftMonth(m, delta);
    emit(
      MonthState<T>(
        serverToday: state.serverToday,
        refreshing: true,
        loaded: false,
      ),
    );
    _query = {'month': target};
    _watch(target);
  }

  void prev() {
    if (canPrev) _go(-1);
  }

  void next() {
    if (canNext) _go(1);
  }

  /// Pull to refresh: bypasses the 10 s coalescing.
  Future<void> refresh() => _reads
      .refresh(_entryId, _path, query: _query, force: true)
      .catchError((Object _) {});

  @override
  Future<void> close() async {
    await _sub?.cancel();
    return super.close();
  }
}
