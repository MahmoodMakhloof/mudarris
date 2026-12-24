import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/repos/classes_repository.dart';
import 'package:mudarris_teacher/data/repos/groups_repository.dart';
import 'package:mudarris_teacher/features/home/home_cubit.dart';

import '../../support/fake_attendance.dart';
import '../../support/fake_classes.dart';
import '../../support/fake_groups.dart';
import '../../support/fake_money.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_registrations.dart';

const _g1 = '00000000-0000-4000-8000-000000000001';
const _g2 = '00000000-0000-4000-8000-000000000002';
const _g3 = '00000000-0000-4000-8000-000000000003';
const _s1 = '00000000-0000-4000-8000-0000000000a1';
const _s2 = '00000000-0000-4000-8000-0000000000a2';
const _r1 = '00000000-0000-4000-8000-0000000000c1';

// 2026-12-04 is a Friday, 2026-12-05 a Saturday.
final _fri2330Utc = DateTime.utc(2026, 12, 4, 23, 30);
// Saturday 18:00 in Cairo (UTC+2 in December): the 17:00 slots have started.
final _sat18Cairo = DateTime.utc(2026, 12, 5, 16);

GroupEntry _group(
  String id,
  String day, {
  String name = 'مجموعة',
  String status = 'active',
}) => GroupEntry(
  GroupRow.fromJson({
    ...groupJson(id, name: name),
    'status': status,
    'schedule': [
      {'day': day, 'time': '17:00', 'durationMinutes': 90},
    ],
  }),
  pending: false,
);

PermissionSet _perms(String role, List<String> perms) =>
    PermissionSet.fromClaims(
      Claims(userId: 'u', tenantId: 't', role: role, perms: perms),
    );

List<String> _preset(String name) {
  final json =
      jsonDecode(File('test/fixtures/role_presets.json').readAsStringSync())
          as Map<String, dynamic>;
  return ((json['presets'] as Map)[name] as List).cast<String>();
}

class _Rig {
  _Rig({
    PermissionSet? permissions,
    DateTime? now,
    List<GroupEntry>? groupEntries,
    this.classes,
  }) : groups = FakeGroupsAccess(
         groupEntries ??
             [
               _group(_g1, 'saturday', name: 'سبت'),
               _group(_g2, 'friday', name: 'جمعة'),
             ],
       ),
       money = FakeMoneyAccess(),
       attendance = FakeAttendanceAccess(),
       registrations = FakeRegistrationsAccess() {
    cubit = HomeCubit(
      permissions: permissions ?? _perms('owner', const []),
      groups: groups,
      money: money,
      attendance: attendance,
      registrations: registrations,
      classes: classes,
      profile: FakeProfileAccess(profileJson()),
      now: () => now ?? _sat18Cairo,
    );
  }

  final FakeGroupsAccess groups;
  final FakeMoneyAccess money;
  final FakeAttendanceAccess attendance;
  final FakeRegistrationsAccess registrations;
  final FakeClassesAccess? classes;
  late final HomeCubit cubit;

  Future<HomeState> settled() async {
    await pumpEventQueue();
    return cubit.state;
  }
}

void main() {
  group('HomeCubit today in the tenant timezone', () {
    test('23:30 UTC on a Friday is already Saturday in Cairo', () async {
      final rig = _Rig(now: _fri2330Utc);
      final s = await rig.settled();
      expect(s.today, '2026-12-05');
      expect([for (final g in s.todayGroups) g.id], [_g1]);
      await rig.cubit.close();
    });

    test('earlier on the same UTC day it is still Friday', () async {
      final rig = _Rig(now: DateTime.utc(2026, 12, 4, 12));
      final s = await rig.settled();
      expect(s.today, '2026-12-04');
      expect([for (final g in s.todayGroups) g.id], [_g2]);
      await rig.cubit.close();
    });

    test('month boundary: 22:30 UTC on Nov 30 is December in Cairo', () async {
      final rig = _Rig(now: DateTime.utc(2026, 11, 30, 22, 30));
      rig.money.views = [
        invoiceView(_s1, '2026-11', net: '300.00', collected: '300.00'),
        invoiceView(_s1, '2026-12', net: '300.00', collected: '100.00'),
      ];
      final s = await rig.settled();
      expect(s.today, '2026-12-01');
      expect(s.collectedThisMonth, Money.parse('100.00'));
      await rig.cubit.close();
    });

    test('inactive groups are not today groups', () async {
      final rig = _Rig(
        groupEntries: [
          _group(_g1, 'saturday'),
          _group(_g3, 'saturday', status: 'archived'),
        ],
      );
      final s = await rig.settled();
      expect([for (final g in s.todayGroups) g.id], [_g1]);
      await rig.cubit.close();
    });
  });

  group('HomeCubit classes as they are held', () {
    test('one cancelled is not today; one moved here is, at its hour', () async {
      final classes = FakeClassesAccess(
        todayValue: '2026-12-05',
        initial: [
          classDay(_g1, '2026-12-05', plan: ClassPlan.cancelled),
          classDay(
            _g2,
            '2026-12-04',
            plan: ClassPlan.moved,
            newDate: '2026-12-05',
            newTime: '19:00',
          ),
        ],
      );
      final rig = _Rig(classes: classes);
      var s = await rig.settled();
      expect(
        [for (final c in s.classes) (c.group.id, c.held.time)],
        [(_g2, '19:00')],
      );
      expect((s.next!.group.id, s.next!.startsIn), (_g2, 60));
      expect(s.next!.change!.plan, ClassPlan.moved);
      // The cancelled one is not waiting for its attendance.
      expect(s.missingAttendance, 0);
      // Put back while the page is open: it is there at once, and has started.
      await classes.unplan(_g1, '2026-12-05');
      s = await rig.settled();
      expect([for (final c in s.classes) c.group.id], [_g1, _g2]);
      expect(s.next!.group.id, _g1);
      expect(s.missingAttendance, 1);
      await rig.cubit.close();
    });

    test(
      'where the group stopped, what it owes, and whether it is written',
      () async {
        final classes = FakeClassesAccess(
          todayValue: '2026-12-05',
          initial: [
            classDay(_g1, '2026-11-28', topic: 'الدوال'),
            classDay(_g1, '2026-11-21', topic: 'المعادلات', homework: 'ص 33'),
          ],
        );
        final rig = _Rig(classes: classes);
        var n = (await rig.settled()).next!;
        expect((n.stoppedAt, n.homework, n.logged), ('الدوال', 'ص 33', false));
        await classes.log(
          groupId: _g1,
          date: '2026-12-05',
          topic: 'النهايات',
          homework: '',
        );
        n = (await rig.settled()).next!;
        // Today's own is not where it stopped before today.
        expect((n.stoppedAt, n.logged), ('الدوال', true));
        await rig.cubit.close();
      },
    );

    test('classes over, marked and not written, for who writes', () async {
      // Saturday 20:00: the class of five is over.
      final late = DateTime.utc(2026, 12, 5, 18);
      Future<int?> unwritten({
        List<ClassDayEntry> logs = const [],
        PermissionSet? permissions,
        bool marked = true,
      }) async {
        final rig = _Rig(
          now: late,
          permissions: permissions,
          classes: FakeClassesAccess(todayValue: '2026-12-05', initial: logs),
        );
        if (marked) {
          rig.attendance.entries = [
            attendanceEntry(_s1, _g1, '2026-12-05', AttendanceStatus.present),
          ];
        }
        final s = await rig.settled();
        await rig.cubit.close();
        return s.unwritten;
      }

      final before = [classDay(_g1, '2026-11-28', topic: 'الدوال')];
      // Somebody who never wrote is not asked to.
      expect(await unwritten(), isNull);
      expect(await unwritten(logs: before), 1);
      expect(await unwritten(logs: before, marked: false), 0);
      expect(
        await unwritten(
          logs: [
            ...before,
            classDay(_g1, '2026-12-05', topic: 'س'),
          ],
        ),
        0,
      );
      expect(
        await unwritten(
          logs: before,
          permissions: _perms('assistant', const [
            'view_groups',
            'view_attendance',
          ]),
        ),
        isNull,
      );
    });
  });

  group('HomeCubit money gating (P3-26h)', () {
    test(
      'cashier preset sees collectedThisMonth (confirmed + local pending)',
      () async {
        final rig = _Rig(permissions: _perms('cashier', _preset('cashier')));
        rig.money.views = [
          invoiceView(_s1, '2026-12', collected: '100.00', pending: '40.00'),
          invoiceView(_s2, '2026-12', collected: '50.50', status: 'partial'),
          invoiceView(_s2, '2026-11', collected: '999.00'),
        ];
        final s = await rig.settled();
        // Display basis (P3-HOMEBASIS): confirmed + this device's pending
        // payments, this tenant month only.
        expect(s.collectedThisMonth, Money.parse('190.50'));
        await rig.cubit.close();
      },
    );

    test('an assistant without view_payments gets null', () async {
      final rig = _Rig(
        permissions: _perms('assistant', const [
          'view_invoices',
          'view_groups',
        ]),
      );
      rig.money.views = [invoiceView(_s1, '2026-12', collected: '100.00')];
      final s = await rig.settled();
      expect(s.collectedThisMonth, isNull);
      expect(s.unpaidCount, 1);
      await rig.cubit.close();
    });

    test('view_payments alone (no view_invoices) also gets null', () async {
      final rig = _Rig(
        permissions: _perms('assistant', const ['view_payments']),
      );
      rig.money.views = [invoiceView(_s1, '2026-12', collected: '100.00')];
      final s = await rig.settled();
      expect(s.collectedThisMonth, isNull);
      expect(s.unpaidCount, isNull);
      await rig.cubit.close();
    });

    test('the owner sees everything', () async {
      final rig = _Rig();
      final s = await rig.settled();
      expect(s.collectedThisMonth, Money.zero);
      expect(s.unpaidCount, 0);
      expect(s.openConflicts, 0);
      expect(s.pendingRegistrations, 0);
      expect(s.missingAttendance, 1);
      await rig.cubit.close();
    });

    test('a user with no permissions sees nothing (fail closed)', () async {
      final rig = _Rig(permissions: _perms('assistant', const []));
      rig.money.views = [invoiceView(_s1, '2026-12', collected: '100.00')];
      rig.money.conflicts = [conflictRow(_s1)];
      rig.registrations.rows = [registrationRow(_r1)];
      final s = await rig.settled();
      expect(s.loaded, isTrue);
      expect(s.groupsVisible, isFalse);
      expect(s.todayGroups, isEmpty);
      expect(s.collectedThisMonth, isNull);
      expect(s.unpaidCount, isNull);
      expect(s.openConflicts, isNull);
      expect(s.pendingRegistrations, isNull);
      expect(s.missingAttendance, isNull);
      await rig.cubit.close();
    });
  });

  group('HomeCubit counts', () {
    test('unpaidCount counts invoices with something still owed', () async {
      final rig = _Rig();
      rig.money.views = [
        invoiceView(_s1, '2026-12', status: 'pending'),
        invoiceView(_s2, '2026-11', status: 'partial', collected: '100.00'),
        invoiceView(_s2, '2026-12', status: 'paid', collected: '300.00'),
      ];
      expect((await rig.settled()).unpaidCount, 2);
      await rig.cubit.close();
    });

    test('missingAttendance: today sessions with no attendance row', () async {
      final rig = _Rig(
        groupEntries: [
          _group(_g1, 'saturday'),
          _group(_g3, 'saturday'),
          _group(_g2, 'friday'),
        ],
      );
      rig.attendance.entries = [
        attendanceEntry(_s1, _g1, '2026-12-05', AttendanceStatus.present),
        // A row for another day does not count.
        attendanceEntry(_s1, _g3, '2026-12-04', AttendanceStatus.present),
      ];
      final s = await rig.settled();
      expect(s.missingAttendance, 1);
      await rig.cubit.close();
    });

    test('pendingRegistrations and openConflicts', () async {
      final rig = _Rig();
      rig.registrations.rows = [
        registrationRow(_r1),
        registrationRow('00000000-0000-4000-8000-0000000000c2', name: 'علي'),
      ];
      rig.money.conflicts = [conflictRow(_s1), conflictRow(_s2, n: 2)];
      final s = await rig.settled();
      expect(s.pendingRegistrations, 2);
      expect(s.openConflicts, 2);
      await rig.cubit.close();
    });
  });

  group('HomeCubit follows the feeds live', () {
    test('every source re-emits the state', () async {
      final rig = _Rig();
      var s = await rig.settled();
      expect(
        (s.pendingRegistrations, s.openConflicts, s.unpaidCount),
        (0, 0, 0),
      );
      expect(s.missingAttendance, 1);

      rig.registrations.rows = [registrationRow(_r1)];
      rig.registrations.notify();
      rig.money.conflicts = [conflictRow(_s1)];
      rig.money.views = [invoiceView(_s1, '2026-12', collected: '25.00')];
      rig.money.notify();
      await rig.attendance.mark(
        studentId: _s1,
        groupId: _g1,
        date: '2026-12-05',
        status: AttendanceStatus.present,
      );
      s = await rig.settled();
      expect(s.pendingRegistrations, 1);
      expect(s.unpaidCount, 1);
      expect(s.collectedThisMonth, Money.parse('25.00'));
      expect(s.missingAttendance, 0);

      rig.groups.entries = [
        ...rig.groups.entries,
        _group(_g3, 'saturday', name: 'جديدة'),
      ];
      rig.groups.notify();
      s = await rig.settled();
      expect([for (final g in s.todayGroups) g.id], [_g1, _g3]);
      expect(s.missingAttendance, 1);
      await rig.cubit.close();
    });

    test('refresh moves to the new day when midnight passed', () async {
      var clock = DateTime.utc(2026, 12, 4, 12);
      final groups = FakeGroupsAccess([
        _group(_g1, 'saturday'),
        _group(_g2, 'friday'),
      ]);
      final cubit = HomeCubit(
        permissions: _perms('owner', const []),
        groups: groups,
        money: FakeMoneyAccess(),
        attendance: FakeAttendanceAccess(),
        registrations: FakeRegistrationsAccess(),
        profile: FakeProfileAccess(profileJson()),
        now: () => clock,
      );
      await pumpEventQueue();
      expect([for (final g in cubit.state.todayGroups) g.id], [_g2]);
      clock = DateTime.utc(2026, 12, 4, 23, 30);
      await cubit.refresh();
      await pumpEventQueue();
      expect(cubit.state.today, '2026-12-05');
      expect([for (final g in cubit.state.todayGroups) g.id], [_g1]);
      await cubit.close();
    });
  });

  group('HomeCubit review fixes', () {
    test('missingAttendance ignores sessions that start later today', () async {
      // Saturday 08:00 Cairo: the 17:00 session has not started.
      final early = _Rig(now: DateTime.utc(2026, 12, 5, 6));
      expect((await early.settled()).missingAttendance, 0);
      await early.cubit.close();
      final late = _Rig(now: _sat18Cairo);
      expect((await late.settled()).missingAttendance, 1);
      await late.cubit.close();
    });

    test('a session counts from its exact start time', () async {
      final at = _Rig(now: DateTime.utc(2026, 12, 5, 15)); // 17:00 Cairo
      expect((await at.settled()).missingAttendance, 1);
      await at.cubit.close();
      final before = _Rig(now: DateTime.utc(2026, 12, 5, 14, 59));
      expect((await before.settled()).missingAttendance, 0);
      await before.cubit.close();
    });

    test('a group with two started slots counts once', () async {
      final g = GroupEntry(
        GroupRow.fromJson({
          ...groupJson(_g1),
          'schedule': [
            {'day': 'saturday', 'time': '09:00', 'durationMinutes': 60},
            {'day': 'saturday', 'time': '12:00', 'durationMinutes': 60},
          ],
        }),
        pending: false,
      );
      final rig = _Rig(groupEntries: [g], now: _sat18Cairo);
      expect((await rig.settled()).missingAttendance, 1);
      await rig.cubit.close();
    });

    test('hero and unpaidCount share the display basis', () async {
      final rig = _Rig();
      rig.money.views = [
        // Fully covered by a local pending payment: not unpaid, counted in hero.
        invoiceView(_s1, '2026-12', collected: '100.00', pending: '200.00'),
        invoiceView(_s2, '2026-12', collected: '50.00'),
      ];
      final s = await rig.settled();
      expect(s.collectedThisMonth, Money.parse('350.00'));
      expect(s.unpaidCount, 1);
      await rig.cubit.close();
    });

    test('cancelled invoices are excluded from the month sum', () async {
      final rig = _Rig();
      rig.money.views = [
        invoiceView(_s1, '2026-12', collected: '100.00'),
        invoiceView(_s2, '2026-12', collected: '70.00', status: 'cancelled'),
      ];
      expect((await rig.settled()).collectedThisMonth, Money.parse('100.00'));
      await rig.cubit.close();
    });

    test('overdueCount counts only truly overdue unpaid invoices', () async {
      final rig = _Rig();
      rig.money.views = [
        invoiceView(_s1, '2026-11', overdue: true),
        invoiceView(_s2, '2026-12'),
      ];
      final s = await rig.settled();
      expect(s.unpaidCount, 2);
      expect(s.overdueCount, 1);
      await rig.cubit.close();
    });

    test('loading is distinct from hidden', () async {
      final owner = _Rig();
      final first = await owner.cubit.stream.first;
      expect(first.loaded, isTrue);
      expect(first.showCollected, isTrue);
      expect(first.collectedThisMonth, isNull); // still loading
      expect(first.showUnpaid, isTrue);
      expect(first.showAttendance, isTrue);
      await owner.cubit.close();

      final none = _Rig(permissions: _perms('assistant', const []));
      final h = await none.cubit.stream.first;
      expect(h.showCollected, isFalse);
      expect(h.showUnpaid, isFalse);
      expect(h.showConflicts, isFalse);
      expect(h.showRegistrations, isFalse);
      expect(h.showAttendance, isFalse);
      await none.cubit.close();
    });

    test('close survives a cancel that throws', () async {
      final cubit = HomeCubit(
        permissions: _perms('owner', const []),
        groups: FakeGroupsAccess([]),
        money: _ThrowingCancelMoney(),
        attendance: FakeAttendanceAccess(),
        registrations: FakeRegistrationsAccess(),
        profile: FakeProfileAccess(profileJson()),
        now: () => _sat18Cairo,
      );
      await pumpEventQueue();
      await cubit.close();
      await pumpEventQueue();
      expect(cubit.isClosed, isTrue);
    });
  });

  group('stream errors', () {
    test('a failing feed is flagged, and retry recovers', () async {
      final money = FakeMoneyAccess()..conflictsError = true;
      final cubit = HomeCubit(
        permissions: _perms('owner', const []),
        groups: FakeGroupsAccess([]),
        money: money,
        attendance: FakeAttendanceAccess(),
        registrations: FakeRegistrationsAccess(),
        profile: FakeProfileAccess(profileJson()),
        now: () => _sat18Cairo,
      );
      await pumpEventQueue();
      expect(cubit.state.loadFailed, isTrue);
      expect(cubit.state.openConflicts, isNull);
      money.conflictsError = false;
      await cubit.retry();
      await pumpEventQueue();
      expect(cubit.state.loadFailed, isFalse);
      expect(cubit.state.openConflicts, 0);
      await cubit.close();
    });
  });
}

class _ThrowingCancelMoney extends FakeMoneyAccess {
  @override
  Stream<List<MoneyConflictRow>> watchConflicts() {
    final c = StreamController<List<MoneyConflictRow>>(
      onCancel: () => throw StateError('cancel failed'),
    )..add(const []);
    return c.stream;
  }
}
