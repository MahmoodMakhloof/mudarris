import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_family/app/di.dart';
import 'package:mudarris_family/data/family_read_repository.dart';
import 'package:mudarris_family/data/keyring_store.dart';
import 'package:mudarris_family/features/notifications/notification_prefs_cubit.dart';

import 'notifications_harness.dart';

const _prefsPath = '/family/notification-preferences';
const _all = [
  'attendance_present',
  'attendance_absent',
  'homework',
  'homework_set',
  'class_change',
  'payment_recorded',
  'exam_result',
  'daily_summary',
];

NotificationPrefsCubit _cubit(
  KeyEntry e, {
  Future<bool> Function(String)? re,
}) => NotificationPrefsCubit(
  reads: getIt<FamilyReadRepository>(),
  keyring: getIt<KeyringStore>(),
  api: getIt<FamilyApi>(),
  entry: e,
  recheckScope: re ?? (_) async => false,
);

List<Object?> _puts(NotesBoot b) => [
  for (final r in b.fake.requests.where(
    (r) => r.method == 'PUT' && r.path == _prefsPath,
  ))
    (jsonDecode(r.body!) as Map)['mutedKinds'],
];

typedef _S = NotificationPrefsState;

void main() {
  setUp(() async => resetDependencies());
  tearDown(() async => resetDependencies());

  test("a student key's prefs never offer payment_recorded", () async {
    final b = await bootNotes([
      (
        scope: FamilyScope.student,
        student: 'سلمى',
        tenant: 'أ',
        // Even a misbehaving server listing it must not surface it.
        bodies: {
          _prefsPath: {
            'mutedKinds': ['payment_recorded'],
            'available': _all,
          },
        },
      ),
    ]);
    final c = _cubit(b.entries.single);
    final s = await until<_S>(c.stream, c.state, (s) => s.hasData);
    expect(
      s.available,
      isNot(contains(FamilyNotificationKind.paymentRecorded)),
    );
    expect(s.available, hasLength(7));
    expect(s.muted, isNot(contains(FamilyNotificationKind.paymentRecorded)));
    await c.toggle(FamilyNotificationKind.homework, muted: true);
    final sent = _puts(b).single! as List;
    expect(sent, ['homework'], reason: 'never payment_recorded');
    await c.close();
  });

  test('a parent key offers every kind', () async {
    final b = await bootNotes([
      (scope: FamilyScope.parent, student: 'عمر', tenant: 'أ', bodies: {}),
    ]);
    final c = _cubit(b.entries.single);
    final s = await until<_S>(c.stream, c.state, (s) => s.hasData);
    expect(s.available.map((k) => k.wire), _all);
    expect(s.muted, isEmpty);
    await c.close();
  });

  test('a toggle PUTs the whole mutedKinds list, in available order', () async {
    final b = await bootNotes([
      (
        scope: FamilyScope.parent,
        student: 'عمر',
        tenant: 'أ',
        bodies: {
          _prefsPath: {
            'mutedKinds': ['homework'],
            'available': _all,
          },
        },
      ),
    ]);
    final c = _cubit(b.entries.single);
    await until<_S>(c.stream, c.state, (s) => s.hasData);
    await c.toggle(FamilyNotificationKind.dailySummary, muted: true);
    await c.toggle(FamilyNotificationKind.attendancePresent, muted: true);
    await c.toggle(FamilyNotificationKind.homework, muted: false);
    expect(_puts(b), [
      ['homework', 'daily_summary'],
      ['attendance_present', 'homework', 'daily_summary'],
      ['attendance_present', 'daily_summary'],
    ]);
    expect(c.state.muted, {
      FamilyNotificationKind.attendancePresent,
      FamilyNotificationKind.dailySummary,
    });
    expect(c.state.saveFailed, isFalse);
    await c.close();
  });

  test(
    'a failed PUT reverts the switch and reports it; the key is kept',
    () async {
      final b = await bootNotes([
        (scope: FamilyScope.parent, student: 'عمر', tenant: 'أ', bodies: {}),
      ]);
      final c = _cubit(b.entries.single);
      await until<_S>(c.stream, c.state, (s) => s.hasData);
      b.fake.force(_prefsPath, 500); // armed after the load: the PUT fails
      await c.toggle(FamilyNotificationKind.homework, muted: true);
      expect(c.state.muted, isEmpty);
      expect(c.state.saveFailed, isTrue);
      expect(await getIt<KeyringStore>().entries(), hasLength(1));
      await c.close();
    },
  );

  test('a 401 on the PUT drops only that key', () async {
    final b = await bootNotes([
      (scope: FamilyScope.parent, student: 'عمر', tenant: 'أ', bodies: {}),
      (scope: FamilyScope.student, student: 'سلمى', tenant: 'ب', bodies: {}),
    ]);
    final c = _cubit(b.entries[0]);
    await until<_S>(c.stream, c.state, (s) => s.hasData);
    final token = await getIt<KeyringStore>().token(b.entries[0].entryId);
    b.fake.revokeDevice(token!);
    await c.toggle(FamilyNotificationKind.homework, muted: true);
    final left = await getIt<KeyringStore>().entries();
    expect(left.map((e) => e.entryId), [b.entries[1].entryId]);
    await c.close();
  });

  test(
    'P4-403: a 403 on the prefs read asks the scope re-check once',
    () async {
      final b = await bootNotes([
        (scope: FamilyScope.parent, student: 'عمر', tenant: 'أ', bodies: {}),
      ]);
      b.fake.force(_prefsPath, 403, times: 5);
      final asked = <String>[];
      final c = _cubit(
        b.entries.single,
        re: (id) async {
          asked.add(id);
          return false;
        },
      );
      await settle(400);
      expect(asked, hasLength(1));
      expect(await getIt<KeyringStore>().entries(), hasLength(1));
      await c.close();
    },
  );

  test(
    'P4-403: a 403 on the PUT asks the scope re-check once and reverts',
    () async {
      final b = await bootNotes([
        (scope: FamilyScope.parent, student: 'عمر', tenant: 'أ', bodies: {}),
      ]);
      final asked = <String>[];
      final c = _cubit(
        b.entries.single,
        re: (id) async {
          asked.add(id);
          return false;
        },
      );
      await until<_S>(c.stream, c.state, (s) => s.hasData);
      b.fake.force(_prefsPath, 403);
      await c.toggle(FamilyNotificationKind.homework, muted: true);
      expect(asked, hasLength(1));
      expect(c.state.muted, isEmpty);
      expect(c.state.saveFailed, isTrue);
      expect(await getIt<KeyringStore>().entries(), hasLength(1));
      await c.close();
    },
  );
}
