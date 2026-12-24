import 'dart:async';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/repos/follow_up_repository.dart';

/// A [FollowUpAccess] over what the test says; the reads themselves are covered on a real database.
class FakeFollowUpAccess implements FollowUpAccess {
  FakeFollowUpAccess({this.list = const [], this.months = const {}});

  List<FollowUp> list;
  Map<String, Map<String, MonthRecord>> months;
  final done = <String>[];
  final asked = <Set<Concern>>[];
  final owed = <Map<String, ({int months, Money left})>>[];
  Object? error;
  final _changes = StreamController<void>.broadcast();

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Future<List<FollowUp>> needing({
    required String today,
    required Set<Concern> concerns,
    Map<String, ({int months, Money left})> owing = const {},
  }) async {
    if (error != null) throw error!;
    asked.add(concerns);
    owed.add(owing);
    return [
      for (final f in list)
        if (!done.contains(f.student.id) &&
            f.concerns.intersection(concerns).isNotEmpty)
          f,
    ];
  }

  @override
  Future<void> dealtWith(FollowUp f) async {
    done.add(f.student.id);
    _changes.add(null);
  }

  @override
  Future<void> bringBack(String studentId) async {
    done.remove(studentId);
    _changes.add(null);
  }

  @override
  Future<Map<String, MonthRecord>> month(String month) async =>
      months[month] ?? const {};
}
