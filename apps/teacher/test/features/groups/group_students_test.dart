import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/app/app.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/data/repos/groups_repository.dart';
import 'package:mudarris_teacher/data/repos/students_repository.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_groups.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_students.dart';
import '../../support/fake_sync.dart';
import '../../support/pump_app.dart';

String _id(int n) => '00000000-0000-4000-8000-${n.toString().padLeft(12, '0')}';

GroupEntry _group(int n, String name, {int? max}) => GroupEntry(
  GroupRow.fromJson(groupJson(_id(n), name: name, maxStudents: max)),
  pending: false,
);

StudentEntry _student(int n, String name, {int group = 1, String? status}) =>
    StudentEntry(
      StudentRow.fromJson(
        studentJson(
          _id(n),
          name: name,
          groupId: _id(group),
          status: status ?? 'active',
        ),
      ),
      pending: false,
    );

void main() {
  Future<void> pump(
    WidgetTester tester,
    String at, {
    String role = 'owner',
    List<String> perms = const [],
  }) async {
    tallScreen(tester);
    final auth = FakeAuthCubit(readyAs(role, perms));
    final router = buildRouter(auth: auth);
    await tester.pumpWidget(
      TeacherApp(
        router: router,
        auth: auth,
        sync: FakeSyncAccess()
          ..groups = FakeGroupsAccess([
            _group(1, 'السبت', max: 2),
            _group(2, 'الأحد'),
          ])
          ..students = FakeStudentsAccess([
            _student(11, 'منى سعيد'),
            _student(12, 'علي حسن'),
            _student(13, 'نور خالد', status: 'inactive'),
          ])
          ..profile = FakeProfileAccess(profileJson()),
      ),
    );
    await tester.pumpAndSettle();
    router.go(at);
    await tester.pumpAndSettle();
  }

  testWidgets('the list says how many come to each group, and of how many', (
    tester,
  ) async {
    await pump(tester, '/groups');
    expect(find.text('2'), findsOneWidget);
    expect(find.text('من 2'), findsOneWidget);
    expect(find.text('0'), findsOneWidget);
    expect(find.text('طالب'), findsOneWidget);
  });

  testWidgets('whoever may not see students sees no number, not a zero', (
    tester,
  ) async {
    await pump(
      tester,
      '/groups',
      role: 'employee',
      perms: const ['view_groups'],
    );
    expect(find.text('السبت'), findsOneWidget);
    expect(find.text('0'), findsNothing);
    expect(find.text('طالب'), findsNothing);
  });

  testWidgets(
    'a group is who comes to it: full by its limit, the rest folded',
    (tester) async {
      await pump(tester, '/groups/${_id(1)}');
      expect(find.text('الطلاب (2 من 2)'), findsOneWidget);
      expect(find.text('مكتملة'), findsOneWidget);
      expect(find.text('منى سعيد'), findsOneWidget);
      expect(find.text('نور خالد'), findsNothing);
      await tester.tap(find.byKey(const Key('showLeft')));
      await tester.pumpAndSettle();
      expect(find.text('نور خالد'), findsOneWidget);
    },
  );

  testWidgets('without a limit there is only the number', (tester) async {
    await pump(tester, '/groups/${_id(2)}');
    expect(find.text('الطلاب (0)'), findsOneWidget);
    expect(find.text('مكتملة'), findsNothing);
  });
}
