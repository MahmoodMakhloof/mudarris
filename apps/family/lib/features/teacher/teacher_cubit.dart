import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';

import '../../core/decode_recheck.dart';
import '../../data/family_read_repository.dart';

class TeacherState {
  const TeacherState({
    this.teacher,
    this.fetchedAt,
    this.refreshing = false,
    this.error,
    this.loaded = false,
    this.rechecking = false,
  });

  final TeacherBrand? teacher;
  final DateTime? fetchedAt;
  final bool refreshing;
  final FamilyReadError? error;
  final bool loaded;
  final bool rechecking;
}

/// `GET /family/teacher` for one entry (both scopes read it). A body that does
/// not decode, or a 403, goes through the shared P4-15d / P4-403 re-check.
class TeacherCubit extends Cubit<TeacherState> {
  TeacherCubit({
    required FamilyReadRepository reads,
    required String entryId,
    required Future<bool> Function(String entryId) recheckScope,
  }) : _reads = reads,
       _entryId = entryId,
       _follow = DecodeRecheck(
         reads: reads,
         entryId: entryId,
         recheck: recheckScope,
       ),
       super(const TeacherState()) {
    _sub = _reads
        .watch<TeacherBrand>(_entryId, path, TeacherBrand.fromJson)
        .listen(_onCached);
  }

  static const path = '/family/teacher';

  final FamilyReadRepository _reads;
  final String _entryId;
  final DecodeRecheck _follow;
  StreamSubscription<Cached<TeacherBrand>>? _sub;

  void _onCached(Cached<TeacherBrand> c) {
    if (isClosed) return;
    final follow = _follow.arm(c);
    emit(
      TeacherState(
        teacher: c.data,
        fetchedAt: c.fetchedAt,
        refreshing: c.refreshing,
        error: c.error,
        loaded: true,
        rechecking: _follow.rechecking,
      ),
    );
    if (follow) {
      unawaited(
        _follow.run(path, () {
          if (isClosed) return;
          emit(
            TeacherState(
              teacher: state.teacher,
              fetchedAt: state.fetchedAt,
              refreshing: state.refreshing,
              error: state.error,
              loaded: state.loaded,
            ),
          );
        }),
      );
    }
  }

  Future<void> refresh() =>
      _reads.refresh(_entryId, path, force: true).catchError((Object _) {});

  @override
  Future<void> close() async {
    await _sub?.cancel();
    return super.close();
  }
}
