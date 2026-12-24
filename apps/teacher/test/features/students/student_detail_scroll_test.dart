import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_teacher/features/students/student_detail_page.dart';
import 'package:mudarris_teacher/features/students/student_tabs.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_students.dart';
import '../../support/pump_app.dart';

const _id = '00000000-0000-4000-8000-0000000000a1';

StudentTab _tab(String id, String title) => StudentTab(
  id: id,
  title: title,
  icon: Icons.circle_outlined,
  permission: 'view_students',
  section: MdSection.home,
  builder: (context, ctx) => ListView(
    children: [
      for (var i = 0; i < 60; i++)
        SizedBox(height: 40, child: Text('$title $i')),
    ],
  ),
);

void main() {
  testWidgets('the tabs stop under the clock and the battery, not behind them', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(360, 640)
      ..devicePixelRatio = 1
      ..padding = const FakeViewPadding(top: 40)
      ..viewPadding = const FakeViewPadding(top: 40);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      wrapApp(
        FakeAuthCubit(readyAs('owner')),
        StudentDetailPage(
          students: FakeStudentsAccess([studentEntry(_id)]),
          studentId: _id,
          tabs: [_tab('a', 'الأول'), _tab('b', 'التاني')],
        ),
      ),
    );
    await tester.pumpAndSettle();
    // At rest the header starts under the status bar, once.
    final title = find.text('الطالب');
    expect(tester.getRect(title).top, inInclusiveRange(40, 90));

    await tester.drag(find.text('الأول 1'), const Offset(0, -500));
    await tester.pumpAndSettle();
    final tabs = tester.getRect(find.byType(MdSectionTabs));
    expect(tabs.top, inInclusiveRange(40, 60));
    // The icons up there stay readable: the header's colour stays under them.
    final style = tester
        .widgetList<AnnotatedRegion<SystemUiOverlayStyle>>(
          find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
        )
        .last;
    expect(style.value.statusBarIconBrightness, Brightness.light);

    // Another tab opened from here starts with its first line in sight, not behind the tabs.
    await tester.tap(find.text('التاني'));
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.text('التاني 0')).top,
      greaterThanOrEqualTo(tabs.bottom),
    );
    expect(find.text('التاني 0').hitTestable(), findsOneWidget);
  });
}
