import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';

import '../../core/decode_recheck.dart';
import '../../data/family_read_repository.dart';

const examsPath = '/family/exams';
const examsPageSize = 20;

class ExamsState {
  const ExamsState({
    this.items = const [],
    this.trend = const [],
    this.fetchedAt,
    this.refreshing = false,
    this.error,
    this.loaded = false,
    this.rechecking = false,
    this.hasMore = false,
    this.loadingMore = false,
    this.moreFailed = false,
    this.hasData = false,
  });

  final List<ExamSummary> items;

  /// The first page's trend, oldest first (without the ones that have no percent).
  final List<TrendPoint> trend;
  final DateTime? fetchedAt;
  final bool refreshing;
  final FamilyReadError? error;
  final bool loaded;
  final bool rechecking;
  final bool hasMore;
  final bool loadingMore;
  final bool moreFailed;

  /// The first page has been decoded (it may be empty).
  final bool hasData;
}

/// `GET /family/exams` paged by `before`. Every page is its own cache entry
/// (`limit=20`, then `limit=20&before=<last submittedAt>`). The cursor is the
/// last item's `submittedAt` exactly as received (P4-15c). Paging stops on an
/// empty page or one shorter than the limit; a longer page (a tie) is normal.
class ExamsCubit extends Cubit<ExamsState> {
  ExamsCubit({
    required FamilyReadRepository reads,
    required String entryId,
    required Future<bool> Function(String entryId) recheckScope,
  }) : _reads = reads,
       _entryId = entryId,
       _recheck = recheckScope,
       _follow = DecodeRecheck(
         reads: reads,
         entryId: entryId,
         recheck: recheckScope,
       ),
       super(const ExamsState()) {
    _watchFirst();
  }

  final FamilyReadRepository _reads;
  final String _entryId;
  final DecodeRecheck _follow;
  late final DecodeRecheck _followMore = DecodeRecheck(
    reads: _reads,
    entryId: _entryId,
    recheck: _recheck,
  );
  final Future<bool> Function(String entryId) _recheck;
  final _pages = <Cached<ExamList>?>[];
  final _subs = <StreamSubscription<Cached<ExamList>>>[];
  final _cursors = <String?>[];

  static Map<String, String> _query(String? before) => {
    'limit': '$examsPageSize',
    'before': ?before,
  };

  void _watchFirst() {
    _cursors
      ..clear()
      ..add(null);
    _pages
      ..clear()
      ..add(null);
    _follow.rechecking = false;
    _subs.add(
      _reads
          .watch<ExamList>(
            _entryId,
            examsPath,
            ExamList.fromJson,
            query: _query(null),
          )
          .listen((c) => _onPage(0, c)),
    );
  }

  void _onPage(int i, Cached<ExamList> c) {
    if (isClosed || i >= _pages.length) return;
    _pages[i] = c;
    if (i == 0) {
      final follow = _follow.arm(c as Cached<Object>);
      _publish();
      if (follow) {
        unawaited(
          _follow.run(examsPath, () {
            if (!isClosed) _publish();
          }, query: _query(null)),
        );
      }
      return;
    }
    // P4-403 holds for every page: a 403 on a later page rechecks too.
    final follow = _followMore.arm(c as Cached<Object>);
    _publish();
    if (follow) {
      unawaited(_followMore.run(examsPath, () {}, query: _query(_cursors[i])));
    }
  }

  void _publish() {
    final first = _pages.isEmpty ? null : _pages.first;
    final items = <ExamSummary>[for (final p in _pages) ...?p?.data?.items];
    final last = _pages.last;
    final lastData = last?.data;
    final loadedLast = lastData != null;
    final hasMore =
        loadedLast &&
        lastData.items.length >= examsPageSize &&
        lastData.items.last.submittedAt != null;
    final moreIndex = _pages.length - 1;
    emit(
      ExamsState(
        items: items,
        trend: [
          for (final t in first?.data?.trend ?? const <TrendPoint>[])
            if (t.percent != null) t,
        ],
        fetchedAt: first?.fetchedAt,
        refreshing: first?.refreshing ?? false,
        error: first?.error,
        loaded: first != null,
        rechecking: _follow.rechecking,
        hasMore: hasMore,
        loadingMore: moreIndex > 0 && !loadedLast && last?.error == null,
        hasData: first?.data != null,
        moreFailed: moreIndex > 0 && !loadedLast && last?.error != null,
      ),
    );
  }

  /// The next page, `before` = the last item's `submittedAt` verbatim.
  void loadMore() {
    if (isClosed) return;
    final i = _pages.length - 1;
    final last = _pages[i];
    if (last?.data == null) {
      // The page being fetched failed: try it again.
      if (i > 0) {
        unawaited(
          _reads
              .refresh(
                _entryId,
                examsPath,
                query: _query(_cursors[i]),
                force: true,
              )
              .catchError((Object _) {}),
        );
      }
      return;
    }
    if (!state.hasMore) return;
    final before = last!.data!.items.last.submittedAt;
    final next = _pages.length;
    _cursors.add(before);
    _pages.add(null);
    _subs.add(
      _reads
          .watch<ExamList>(
            _entryId,
            examsPath,
            ExamList.fromJson,
            query: _query(before),
          )
          .listen((c) => _onPage(next, c)),
    );
    _publish();
  }

  /// Pull to refresh: back to the first page, bypassing the 10 s coalescing.
  Future<void> refresh() async {
    final extra = _subs.skip(1).toList();
    _subs.removeRange(1, _subs.length);
    for (final s in extra) {
      unawaited(s.cancel());
    }
    _pages.removeRange(1, _pages.length);
    _cursors.removeRange(1, _cursors.length);
    if (!isClosed) _publish();
    await _reads
        .refresh(_entryId, examsPath, query: _query(null), force: true)
        .catchError((Object _) {});
  }

  @override
  Future<void> close() async {
    for (final s in _subs) {
      await s.cancel();
    }
    return super.close();
  }
}
