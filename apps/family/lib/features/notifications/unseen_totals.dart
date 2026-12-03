import 'dart:async';

import 'package:mudarris_api/mudarris_api.dart';

import '../../data/family_read_repository.dart';
import '../../data/keyring_store.dart';
import 'notifications_cubit.dart' show notificationsPageSize, notificationsPath;

/// The app-icon badge: the sum of `unseen` over every key, from each key's
/// first inbox page (the same cache entry the inbox reads, so opening the
/// inbox and marking it seen moves this number without another request).
///
/// Task 15 (push) shows [value] on the launcher icon when a badge package is
/// available; [stream] emits on every change. [reload] re-reads the key list
/// (call it after a key is added); a dropped key reloads on its own.
class UnseenTotals {
  UnseenTotals({
    required FamilyReadRepository reads,
    required KeyringStore keyring,
  }) : _reads = reads,
       _keyring = keyring {
    _droppedSub = _reads.dropped.listen((_) => unawaited(reload()));
  }

  final FamilyReadRepository _reads;
  final KeyringStore _keyring;
  final _ctl = StreamController<int>.broadcast();
  final _perKey = <String, int>{};
  final _subs = <String, StreamSubscription<Cached<NotificationPage>>>{};
  StreamSubscription<KeyDropped>? _droppedSub;
  var _value = 0;
  var _disposed = false;

  int get value => _value;
  Stream<int> get stream => _ctl.stream;

  Future<void> reload() async {
    final entries = await _keyring.entries();
    if (_disposed) return;
    final ids = {for (final e in entries) e.entryId};
    for (final id in _subs.keys.where((k) => !ids.contains(k)).toList()) {
      unawaited(_subs.remove(id)!.cancel());
      _perKey.remove(id);
    }
    for (final id in ids.where((id) => !_subs.containsKey(id))) {
      _subs[id] = _reads
          .watch<NotificationPage>(
            id,
            notificationsPath,
            NotificationPage.fromJson,
            query: {'limit': '$notificationsPageSize'},
          )
          .listen((c) {
            final d = c.data;
            if (d != null) _perKey[id] = d.unseen;
            _emit();
          });
    }
    _emit();
  }

  void _emit() {
    if (_disposed) return;
    final sum = _perKey.values.fold(0, (a, b) => a + b);
    if (sum == _value) return;
    _value = sum;
    _ctl.add(sum);
  }

  Future<void> dispose() async {
    _disposed = true;
    await _droppedSub?.cancel();
    for (final s in _subs.values) {
      await s.cancel();
    }
    _subs.clear();
    unawaited(_ctl.close());
  }
}
