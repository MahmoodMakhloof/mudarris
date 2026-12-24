import 'dart:async';

import 'package:mudarris_teacher/data/repos/groups_repository.dart';

Map<String, dynamic> groupJson(
  String id, {
  String name = 'ثالثة ثانوي',
  String color = '#1F6B52',
  int? maxStudents,
}) => {
  'id': id,
  'name': name,
  'subject': 'math',
  'stage': 'secondary',
  'gradeYear': '3rd_secondary',
  'schedule': [
    {'day': 'saturday', 'time': '17:00', 'durationMinutes': 90},
  ],
  'maxStudents': maxStudents,
  'billingMode': 'monthly',
  'pricePerMonth': '250.00',
  'pricePerSession': '0.00',
  'isOnline': false,
  'color': color,
  'sortOrder': 0,
  'status': 'active',
};

/// A [GroupsAccess] that records every call; no database.
class FakeGroupsAccess implements GroupsAccess {
  FakeGroupsAccess([List<GroupEntry> initial = const []]) : entries = initial;

  List<GroupEntry> entries;
  final _changes = StreamController<void>.broadcast(sync: true);
  final created = <GroupDraft>[];
  final patches = <(String, Map<String, dynamic>)>[];
  final deleted = <String>[];
  Object? createError;

  /// Re-emits the lists (after a test changed them directly).
  void notify() => _changes.add(null);

  @override
  Stream<List<GroupEntry>> watchAll() async* {
    yield entries;
    await for (final _ in _changes.stream) {
      yield entries;
    }
  }

  @override
  Future<String> create(GroupDraft draft) async {
    if (createError != null) throw createError!;
    created.add(draft);
    return '00000000-0000-4000-8000-${'${900 + created.length}'.padLeft(12, '0')}';
  }

  @override
  Future<void> patch(String id, Map<String, dynamic> fields) async =>
      patches.add((id, fields));

  @override
  Future<void> delete(String id) async {
    deleted.add(id);
    entries = [
      for (final e in entries)
        if (e.group.id != id) e,
    ];
    _changes.add(null);
  }
}
