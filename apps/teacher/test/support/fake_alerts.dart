import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/repos/alerts_repository.dart';

StaffAlert alertItem(
  String id, {
  String kind = 'pending_registration',
  String title = 'طلب تسجيل جديد',
  String body = 'منى سعيد بعتت طلب تسجيل',
  bool seen = false,
  String createdAt = '2026-12-02T10:00:00.000Z',
}) => StaffAlert.fromJson({
  'id': id,
  'kind': kind,
  'title': title,
  'body': body,
  'data': <String, dynamic>{},
  'createdAt': createdAt,
  'seen': seen,
});

/// An [AlertsAccess] with pages set by the test; records every call.
class FakeAlertsAccess implements AlertsAccess {
  FakeAlertsAccess({this.pages = const [], this.unseen = 0});

  /// Page 0 is the newest; page i's `next` is the last id of page i.
  List<List<StaffAlert>> pages;
  int unseen;
  Object? listError;
  Object? seenError;
  final listCalls = <String?>[];
  final seenCalls = <String>[];

  @override
  Future<AlertsPage> list({String? before}) async {
    listCalls.add(before);
    if (listError != null) throw listError!;
    var i = 0;
    if (before != null) {
      i = pages.indexWhere((p) => p.last.id == before) + 1;
    }
    final items = i < pages.length ? pages[i] : const <StaffAlert>[];
    final hasNext = i + 1 < pages.length;
    return AlertsPage.fromJson({
      'items': [
        for (final a in items)
          {
            'id': a.id,
            'kind': a.kind,
            'title': a.title,
            'body': a.body,
            'data': a.data,
            'createdAt': a.createdAt,
            'seen': a.seen,
          },
      ],
      'unseen': unseen,
      'next': hasNext ? items.last.id : null,
    });
  }

  @override
  Future<void> seen(String upTo) async {
    seenCalls.add(upTo);
    if (seenError != null) throw seenError!;
    unseen = 0;
  }
}
