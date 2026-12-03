import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';

import '../../core/decode_recheck.dart';
import '../../data/family_read_repository.dart';

class MoneyState {
  const MoneyState({
    this.money,
    this.fetchedAt,
    this.refreshing = false,
    this.error,
    this.loaded = false,
    this.rechecking = false,
  });

  final MoneyView? money;
  final DateTime? fetchedAt;
  final bool refreshing;
  final FamilyReadError? error;
  final bool loaded;
  final bool rechecking;
}

/// `GET /family/money` for one PARENT entry. Fail closed: any other scope
/// never subscribes, so no money request can leave the device. A body that does
/// not decode goes through the shared P4-15d re-check.
class MoneyCubit extends Cubit<MoneyState> {
  MoneyCubit({
    required FamilyReadRepository reads,
    required String entryId,
    required FamilyScope scope,
    required Future<bool> Function(String entryId) recheckScope,
  }) : _reads = reads,
       _entryId = entryId,
       _parent = scope == FamilyScope.parent,
       _follow = DecodeRecheck(
         reads: reads,
         entryId: entryId,
         recheck: recheckScope,
       ),
       super(const MoneyState()) {
    if (_parent) {
      _sub = _reads
          .watch<MoneyView>(_entryId, path, MoneyView.fromJson)
          .listen(_onCached);
    }
  }

  static const path = '/family/money';

  final FamilyReadRepository _reads;
  final String _entryId;
  final bool _parent;
  final DecodeRecheck _follow;
  StreamSubscription<Cached<MoneyView>>? _sub;

  void _onCached(Cached<MoneyView> c) {
    if (isClosed) return;
    final follow = _follow.arm(c);
    emit(
      MoneyState(
        money: c.data,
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
            MoneyState(
              money: state.money,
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

  Future<void> refresh() {
    if (!_parent) return Future.value();
    return _reads
        .refresh(_entryId, path, force: true)
        .catchError((Object _) {});
  }

  @override
  Future<void> close() async {
    await _sub?.cancel();
    return super.close();
  }
}
