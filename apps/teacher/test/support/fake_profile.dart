import 'dart:async';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/repos/profile_repository.dart';

Map<String, dynamic> profileJson({
  String name = 'سامي',
  String honorific = 'mister',
  String gender = 'male',
  List<String> subjects = const ['math'],
  List<String> grades = const ['1st_secondary'],
  int? quietStart,
  int? quietEnd,
  List<Map<String, String>> reasons = const [],
  int graceDays = 0,
}) => {
  'id': 't1',
  'displayName': name,
  'honorific': honorific,
  'gender': gender,
  'subjects': subjects,
  'gradesTaught': grades,
  'timezone': 'Africa/Cairo',
  'currency': 'EGP',
  'contactPhone': null,
  'slogan': null,
  'bio': null,
  'registrationOpen': true,
  'dailySummaryEnabled': false,
  'dailySummaryHour': 20,
  'quietHoursStart': quietStart,
  'quietHoursEnd': quietEnd,
  'billing': {
    'mode': 'monthly',
    'billDay': 1,
    'halfMonthThreshold': 15,
    'graceDays': graceDays,
    'siblingDiscountPercent': '0.00',
    'exemptionReasons': reasons,
  },
};

/// A [ProfileAccess] that records every call; no database.
class FakeProfileAccess implements ProfileAccess {
  FakeProfileAccess([Map<String, dynamic>? json])
    : _profile = json == null ? null : TeacherProfileRow.fromJson(json);

  final TeacherProfileRow? _profile;
  final _changes = StreamController<void>.broadcast(sync: true);
  List<TeacherLinkRow> links = [];
  final patches = <Map<String, dynamic>>[];
  final linkSets = <(String, String)>[];
  final linkDeletes = <String>[];
  final slugs = <String>[];
  Object? slugError;
  Object? patchError;
  String? slug = 'old-slug';
  Object? slugReadError;

  @override
  Stream<TeacherProfileRow?> watch() async* {
    yield _profile;
    await for (final _ in _changes.stream) {
      yield _profile;
    }
  }

  @override
  Stream<List<TeacherLinkRow>> watchLinks() async* {
    yield links;
    await for (final _ in _changes.stream) {
      yield links;
    }
  }

  @override
  Future<void> patch(Map<String, dynamic> fields) async {
    if (patchError != null) throw patchError!;
    patches.add(fields);
  }

  @override
  Future<void> setLink(String platform, String url, {int? sortOrder}) async {
    linkSets.add((platform, url));
  }

  @override
  Future<void> deleteLink(String platform) async => linkDeletes.add(platform);

  @override
  Future<String?> currentSlug() async {
    if (slugReadError != null) throw slugReadError!;
    return slug;
  }

  @override
  Future<String> setSlug(String s) async {
    slugs.add(s);
    if (slugError != null) throw slugError!;
    slug = s;
    return s;
  }
}
