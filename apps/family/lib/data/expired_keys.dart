import 'dart:async';

import 'package:flutter/foundation.dart';

import 'family_read_repository.dart';

/// A code the server stopped accepting (a `401`): the key is already gone, and
/// the user is told which child it was.
class ExpiredKey {
  const ExpiredKey(this.entryId, this.studentName, this.tenantName);
  final String entryId;
  final String studentName;
  final String tenantName;
}

/// The expired keys the user has not dismissed yet. Held in memory only; the
/// shell shows each one as a banner with a "scan again" action.
class ExpiredKeyNotices extends ChangeNotifier {
  ExpiredKeyNotices(Stream<KeyDropped> dropped) {
    _sub = dropped.where((d) => d.expired).listen((d) {
      _items
        ..removeWhere((e) => e.entryId == d.entryId)
        ..add(ExpiredKey(d.entryId, d.studentName, d.tenantName));
      notifyListeners();
    });
  }

  final _items = <ExpiredKey>[];
  StreamSubscription<KeyDropped>? _sub;

  List<ExpiredKey> get items => List.unmodifiable(_items);

  void dismiss(String entryId) {
    final before = _items.length;
    _items.removeWhere((e) => e.entryId == entryId);
    if (_items.length != before) notifyListeners();
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }
}
