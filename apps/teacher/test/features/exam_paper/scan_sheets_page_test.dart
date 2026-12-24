import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/features/exam_paper/exam_paper_kit.dart';
import 'package:mudarris_teacher/features/exam_paper/scan_sheets_page.dart';
import 'package:mudarris_teacher/features/exam_paper/sheet_layout.dart';
import 'package:mudarris_teacher/features/exam_paper/sheet_photo.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_exam_results.dart';
import '../../support/fake_paper.dart';
import '../../support/fake_results.dart';
import '../../support/pump_app.dart';

void main() {
  late FakeExamResultsAccess results;
  late FakeSheetCamera camera;
  late SheetScan next;
  var opened = 0;

  setUp(() {
    results = FakeExamResultsAccess();
    camera = FakeSheetCamera();
    next = cleanScan(List.filled(10, 1));
    opened = 0;
  });

  Future<void> pump(
    WidgetTester tester,
    ExamPaperKit kit, {
    String role = 'owner',
    List<String> perms = const [],
  }) async {
    tallScreen(tester);
    await tester.pumpWidget(
      wrapApp(
        FakeAuthCubit(readyAs(role, perms)),
        ScanSheetsPage(
          load: () async => kit,
          results: results,
          camera: () {
            opened++;
            return camera;
          },
          read: (jpeg, layout, options) async => next,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> see(
    WidgetTester tester,
    ExamPaperKit kit, {
    String? student,
  }) async {
    final code = SheetCode(
      examId: kit.exam.id,
      studentId: student,
      size: SheetSize.half,
      mark: kit.mark,
    ).encode();
    for (var i = 0; i < 2; i++) {
      camera.see(code);
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  testWidgets('one sheet after the other: the name, the mark, how many are '
      'left', (tester) async {
    final kit = paperKit();
    await pump(tester, kit);
    expect(find.text('اتصحّح 0 من 3'), findsOneWidget);
    expect(find.text('وجّه الكاميرا على ورقة الإجابة كلها'), findsOneWidget);
    await see(tester, kit, student: resStudent1);
    expect(find.text('اتصحّح 1 من 3'), findsOneWidget);
    expect(find.text('أحمد علي'), findsOneWidget);
    expect(find.text('20/20'), findsOneWidget);
    next = cleanScan([...List.filled(9, 1), 0]);
    await see(tester, kit, student: resStudent2);
    expect(find.text('18/20'), findsOneWidget);
    await see(tester, kit, student: paperStudent3);
    expect(find.text('الورق كله اتصحّح'), findsOneWidget);
    expect(find.byKey(const Key('scanDone')), findsOneWidget);
  });

  testWidgets('a row in doubt is settled on the page, then it is saved', (
    tester,
  ) async {
    final kit = paperKit();
    await pump(tester, kit);
    next = cleanScan(List.filled(10, 1), doubt: {4});
    await see(tester, kit, student: resStudent1);
    expect(find.text('أحمد علي'), findsOneWidget);
    expect(find.text('سؤال 5'), findsOneWidget);
    // What it looks like is already chosen; the teacher corrects it.
    await tester.tap(find.byKey(const Key('doubt:4:2')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('checkSave')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('checkSave')), findsNothing);
    expect(find.text('18/20'), findsOneWidget);
  });

  testWidgets('a sheet without a name: who is still without a paper comes '
      'first, who sat it on a phone is not there', (tester) async {
    final kit = paperKit();
    results.put(resultEntry(resStudent1, source: 'paper'));
    results.put(resultEntry(paperStudent3));
    await pump(tester, kit);
    await see(tester, kit);
    expect(find.text('ورقة مين؟'), findsOneWidget);
    expect(find.byKey(const Key('checkName:$paperStudent3')), findsNothing);
    double top(String id) =>
        tester.getTopLeft(find.byKey(Key('checkName:$id'))).dy;
    expect(top(resStudent2), lessThan(top(resStudent1)));
    // The name however it is spelled.
    await tester.enterText(find.byKey(const Key('checkSearch')), 'احمد');
    await tester.pump();
    expect(find.byKey(const Key('checkName:$resStudent2')), findsNothing);
    await tester.enterText(find.byKey(const Key('checkSearch')), '');
    await tester.pump();
    await tester.tap(find.byKey(const Key('checkName:$resStudent2')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('checkSave')));
    await tester.pumpAndSettle();
    expect(results.papers.single['studentId'], resStudent2);
  });

  testWidgets('says that the rest is by hand when the exam has more than '
      'circles', (tester) async {
    final kit = paperKit(numeric: 1);
    await pump(tester, kit);
    await see(tester, kit, student: resStudent1);
    expect(find.text('دي درجة الاختياري. دوس تكمّل الباقي.'), findsOneWidget);
  });

  testWidgets('an exam without circles never opens the camera', (tester) async {
    await pump(tester, paperKit(mcq: 0, essays: 2));
    expect(find.byKey(const Key('noCircles')), findsOneWidget);
    expect(opened, 0);
  });

  testWidgets('without grade_exams the camera is not opened', (tester) async {
    await pump(
      tester,
      paperKit(),
      role: 'assistant',
      perms: const ['view_exams', 'run_exams'],
    );
    expect(opened, 0);
    expect(find.byKey(const Key('camera')), findsNothing);
  });

  testWidgets('the light is one tap away, and leaving closes the camera', (
    tester,
  ) async {
    await pump(tester, paperKit());
    await tester.tap(find.byKey(const Key('light')));
    expect(camera.lights, 1);
    await tester.pumpWidget(const SizedBox());
    expect(camera.disposed, isTrue);
  });
}
