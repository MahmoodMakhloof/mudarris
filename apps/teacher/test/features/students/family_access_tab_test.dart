import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/core/teacher_copy.dart';
import 'package:mudarris_teacher/features/students/student_detail_page.dart';
import 'package:mudarris_teacher/features/students/student_tabs.dart';
import 'package:mudarris_teacher/features/students/tabs/family_access_tab.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_students.dart';
import '../../support/pump_app.dart';

const _id = '00000000-0000-4000-8000-0000000000a1';

StudentTabContext ctx(FakeAccessCodes codes, {List<Uri>? launched}) => StudentTabContext(
  student: StudentRow.fromJson(studentJson(_id, parentPhone: '01012345678')),
  students: FakeStudentsAccess(),
  accessCodes: codes,
  copy: TeacherCopy(TeacherProfileRow.fromJson(profileJson())),
  launch: (u) async {
    launched?.add(u);
    return true;
  },
);

Widget tab(FakeAccessCodes codes, {String role = 'owner', List<String> perms = const [], List<Uri>? launched}) =>
    wrapApp(
      FakeAuthCubit(readyAs(role, perms)),
      Builder(builder: (c) => familyAccessTab.builder(c, ctx(codes, launched: launched))),
    );

void main() {
  testWidgets('hides itself without manage_access_codes', (tester) async {
    final codes = FakeAccessCodes();
    await tester.pumpWidget(tab(codes, role: 'assistant', perms: const ['view_students']));
    await tester.pumpAndSettle();
    expect(find.text('AAAA-BBBB-CCCC'), findsNothing);
    expect(find.byKey(const Key('rotate:parent')), findsNothing);
  });

  testWidgets('the tab host drops the tab without the permission', (tester) async {
    await tester.pumpWidget(wrapApp(
      FakeAuthCubit(readyAs('assistant', const ['view_students'])),
      StudentDetailPage(
        students: FakeStudentsAccess([studentEntry(_id)]),
        studentId: _id,
        tabs: kStudentTabs,
        accessCodes: FakeAccessCodes(),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('كود العائلة'), findsNothing);
  });

  testWidgets('shows both codes and the devices', (tester) async {
    final codes = FakeAccessCodes(devices: [device('d1'), device('d2', scope: 'student', name: null)]);
    await tester.pumpWidget(tab(codes));
    await tester.pumpAndSettle();
    expect(find.text('AAAA-BBBB-CCCC'), findsOneWidget);
    expect(find.text('DDDD-EEEE-FFFF'), findsOneWidget);
    expect(find.text('Pixel'), findsOneWidget);
    expect(find.text('جهاز غير مسمّى'), findsOneWidget);
  });

  testWidgets('rotate asks first, then shows the new code', (tester) async {
    tallScreen(tester);
    final codes = FakeAccessCodes();
    await tester.pumpWidget(tab(codes));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('rotate:parent')));
    await tester.pumpAndSettle();
    expect(codes.rotated, isEmpty);
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();
    expect(codes.rotated, isEmpty);
    await tester.tap(find.byKey(const Key('rotate:parent')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirmRotate')));
    await tester.pumpAndSettle();
    expect(codes.rotated, [AccessScope.parent]);
    expect(find.text('NEWP-NEWP-NEWP'), findsOneWidget);
    expect(find.text('AAAA-BBBB-CCCC'), findsNothing);
  });

  testWidgets('revoking a device removes it', (tester) async {
    final codes = FakeAccessCodes(devices: [device('d1')]);
    await tester.pumpWidget(tab(codes));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('revoke:d1')));
    await tester.pumpAndSettle();
    expect(codes.revoked, ['d1']);
    expect(find.text('Pixel'), findsNothing);
  });

  testWidgets('share opens the wa.me link of the parent', (tester) async {
    final launched = <Uri>[];
    await tester.pumpWidget(tab(FakeAccessCodes(), launched: launched));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('share:parent')));
    await tester.pumpAndSettle();
    expect(launched.single.toString(), startsWith('https://wa.me/201012345678?text='));
    await tester.tap(find.byKey(const Key('share:student')));
    await tester.pumpAndSettle();
    expect(Uri.splitQueryString(launched.last.query)['text'], startsWith('كود الطالب'));
  });

  testWidgets('offline shows a message and retry reloads', (tester) async {
    final codes = FakeAccessCodes()..error = const ApiException(code: 'network', message: 'x', status: 0);
    await tester.pumpWidget(tab(codes));
    await tester.pumpAndSettle();
    expect(find.text('AAAA-BBBB-CCCC'), findsNothing);
    expect(find.byKey(const Key('retry')), findsOneWidget);
    codes.error = null;
    await tester.tap(find.byKey(const Key('retry')));
    await tester.pumpAndSettle();
    expect(find.text('AAAA-BBBB-CCCC'), findsOneWidget);
  });
}
