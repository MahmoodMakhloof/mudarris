import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_api/testing.dart';
import 'package:mudarris_family/app/di.dart';
import 'package:mudarris_family/data/child_groups.dart';
import 'package:mudarris_family/data/keyring_store.dart';

import '../../support/ffi_db_opener.dart';

Map<String, Object?> note(
  String id, {
  String kind = 'homework',
  String at = '2026-12-10T10:00:00.000Z',
  bool seen = false,
  Map<String, Object?> data = const {},
}) => {
  'id': id,
  'kind': kind,
  'title': 'عنوان $id',
  'body': 'نص $id',
  'data': data,
  'createdAt': at,
  'seen': seen,
};

Map<String, Object?> notePage(
  List<Map<String, Object?>> items, {
  String? next,
  int? unseen,
}) => {
  'items': items,
  'unseen': unseen ?? items.where((i) => i['seen'] != true).length,
  'next': next,
};

const inboxPath = '/family/notifications';

class NotesBoot {
  NotesBoot(this.fake, this.entries, this.codes);
  final FakeFamilyApi fake;
  final List<KeyEntry> entries;
  final List<String> codes;

  Iterable<FakeFamilyRequest> posts() =>
      fake.requests.where((r) => r.path == '$inboxPath/seen');

  List<Object?> seenBodies() => [
    for (final r in posts()) (jsonDecode(r.body!) as Map)['upTo'],
  ];

  Iterable<String> paths(String prefix) =>
      fake.requests.map((r) => r.path).where((p) => p.startsWith(prefix));
}

/// One device with a key per [specs] entry: (scope, student, tenant, bodies).
Future<NotesBoot> bootNotes(
  List<
    ({
      FamilyScope scope,
      String student,
      String tenant,
      Map<String, Object?> bodies,
    })
  >
  specs, {
  http.Client Function(http.Client fake)? wrapClient,
}) async {
  final fake = FakeFamilyApi();
  final codes = [
    for (var i = 0; i < specs.length; i++)
      fake.issueCode(
        specs[i].scope,
        studentName: specs[i].student,
        tenantId: 't$i',
        tenantName: specs[i].tenant,
        bodies: specs[i].bodies,
      ),
  ];
  await configureDependencies(
    opener: FfiDbOpener(),
    secureKv: FakeSecureKv(),
    httpClient: wrapClient?.call(fake.client) ?? fake.client,
    apiBaseUrl: 'https://mudarris.online/api',
    deviceName: () async => null,
  );
  final entries = <KeyEntry>[];
  for (final c in codes) {
    final e = await getIt<KeyringStore>().add(
      await getIt<FamilyApi>().redeem(c),
      c,
    );
    await getIt<ChildGroups>().assign(e);
    entries.add((await getIt<KeyringStore>().byId(e.entryId))!);
  }
  return NotesBoot(fake, entries, codes);
}

/// Waits for [test] on [stream] (also checking [current] first).
Future<T> until<T>(
  Stream<T> stream,
  T current,
  bool Function(T) test, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  if (test(current)) return current;
  return stream.firstWhere(test).timeout(timeout);
}

Future<void> settle([int ms = 150]) =>
    Future<void>.delayed(Duration(milliseconds: ms));
