import 'dart:async';
import 'dart:typed_data';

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
  int billDay = 1,
  String accent = 'green',
  String? slogan,
  String? logoVersion,
  String? payWallet,
  String? payInstapay,
  bool feeReminders = false,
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
  'payWallet': payWallet,
  'payInstapay': payInstapay,
  'slogan': slogan,
  'bio': null,
  'registrationOpen': true,
  'accent': accent,
  'pageShowSchedule': false,
  'logoVersion': logoVersion,
  'coverVersion': null,
  'dailySummaryEnabled': false,
  'dailySummaryHour': 20,
  'quietHoursStart': quietStart,
  'quietHoursEnd': quietEnd,
  'feeReminders': feeReminders,
  'billing': {
    'mode': 'monthly',
    'billDay': billDay,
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
  Future<String?> knownSlug() async => slug;

  /// The pictures of the page, and what was asked of them.
  final pictures = <PageMedia, Uint8List>{};
  final mediaSets = <(PageMedia, int, String)>[];
  Object? mediaError;

  @override
  Future<Uint8List?> media(PageMedia kind) async => pictures[kind];

  @override
  Future<void> setMedia(
    PageMedia kind,
    Uint8List bytes,
    String contentType,
  ) async {
    if (mediaError != null) throw mediaError!;
    mediaSets.add((kind, bytes.length, contentType));
    pictures[kind] = bytes;
    _changes.add(null);
  }

  @override
  Future<void> removeMedia(PageMedia kind) async {
    if (mediaError != null) throw mediaError!;
    pictures.remove(kind);
    _changes.add(null);
  }

  @override
  Future<String> setSlug(String s) async {
    slugs.add(s);
    if (slugError != null) throw slugError!;
    slug = s;
    return s;
  }
}
