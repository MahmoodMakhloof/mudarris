import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';

import '../../core/decode_recheck.dart';
import '../../data/family_read_repository.dart';

class ExamDetailState {
  const ExamDetailState({
    this.detail,
    this.fetchedAt,
    this.refreshing = false,
    this.error,
    this.loaded = false,
    this.rechecking = false,
  });

  final ExamDetail? detail;
  final DateTime? fetchedAt;
  final bool refreshing;
  final FamilyReadError? error;
  final bool loaded;
  final bool rechecking;

  /// The server no longer returns this result (hidden, reopened, deleted).
  bool get gone => detail == null && error?.status == 404;
}

/// `GET /family/exams/:examId`. A body that does not decode, or a `403`, goes
/// through the shared scope re-check (P4-15d, P4-403).
///
/// Signed photo URLs: on a storage `403` the viewer calls [refetchPaper], which
/// force-refreshes the detail exactly once (the family ETag is stable within
/// the UTC hour, so the 10 s skip is bypassed and the answer is usually a 304).
/// Every image that fails in the meantime shares that one refetch.
class ExamDetailCubit extends Cubit<ExamDetailState> {
  ExamDetailCubit({
    required FamilyReadRepository reads,
    required String entryId,
    required String examId,
    required Future<bool> Function(String entryId) recheckScope,
  }) : _reads = reads,
       _entryId = entryId,
       path = '/family/exams/$examId',
       _follow = DecodeRecheck(
         reads: reads,
         entryId: entryId,
         recheck: recheckScope,
       ),
       super(const ExamDetailState()) {
    _sub = _reads
        .watch<ExamDetail>(_entryId, path, ExamDetail.fromJson)
        .listen(_onCached);
  }

  final String path;
  final FamilyReadRepository _reads;
  final String _entryId;
  final DecodeRecheck _follow;
  StreamSubscription<Cached<ExamDetail>>? _sub;
  Future<List<String>>? _refetch;
  Completer<ExamDetail?>? _settled;
  var _refetched = false;

  void _onCached(Cached<ExamDetail> c) {
    if (isClosed) return;
    final follow = _follow.arm(c as Cached<Object>);
    emit(
      ExamDetailState(
        detail: c.data,
        fetchedAt: c.fetchedAt,
        refreshing: c.refreshing,
        error: c.error,
        loaded: true,
        rechecking: _follow.rechecking,
      ),
    );
    final w = _settled;
    if (w != null && !w.isCompleted && !c.refreshing) w.complete(c.data);
    if (follow) {
      unawaited(
        _follow.run(path, () {
          if (isClosed) return;
          emit(
            ExamDetailState(
              detail: state.detail,
              fetchedAt: state.fetchedAt,
              refreshing: state.refreshing,
              error: state.error,
              loaded: true,
            ),
          );
        }),
      );
    }
  }

  /// A photo answered `403`: refetch the detail once, then return its current
  /// photo URLs. A second call after that refetch makes no request.
  Future<List<String>> refetchPaper() {
    if (_refetched) return Future.value(_urls);
    return _refetch ??= _doRefetch();
  }

  List<String> get _urls => state.detail?.gradedPaperUrls ?? const [];

  Future<List<String>> _doRefetch() async {
    final w = _settled = Completer<ExamDetail?>();
    try {
      await _reads.refresh(_entryId, path, force: true);
    } on Object {
      // Surfaced through the watch.
    }
    try {
      await w.future.timeout(const Duration(seconds: 5));
    } on Object {
      // Use whatever the screen holds.
    }
    _settled = null;
    _refetched = true;
    _refetch = null;
    return _urls;
  }

  /// The user asked for another try: one more refetch is allowed.
  void allowRefetch() => _refetched = false;

  /// Pull to refresh: bypasses the 10 s coalescing.
  Future<void> refresh() =>
      _reads.refresh(_entryId, path, force: true).catchError((Object _) {});

  @override
  Future<void> close() async {
    await _sub?.cancel();
    return super.close();
  }
}
