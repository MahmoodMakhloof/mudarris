import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/repos/exam_results_repository.dart';
import 'package:mudarris_teacher/data/repos/exams_repository.dart';
import 'package:mudarris_teacher/data/repos/students_repository.dart';
import 'package:mudarris_teacher/features/exams/paper_entry_page.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_exam_results.dart';
import '../../support/fake_exams.dart';
import '../../support/fake_results.dart';
import '../../support/fake_students.dart';
import '../../support/pump_app.dart';

ExamEntry marksExam({String status = 'draft'}) => examEntry(
  fakeExamId,
  kind: 'paper',
  status: status,
  groupId: fakeGroupId,
  paperTotal: '20.00',
);

void main() {
  late FakeExamResultsAccess results;
  late FakeExamsAccess exams;

  Future<void> pump(
    WidgetTester tester, {
    String status = 'draft',
    List<ResultEntry> entries = const [],
    String role = 'owner',
    List<String> perms = const [],
    String firstName = 'أحمد علي',
  }) async {
    tallScreen(tester);
    results = FakeExamResultsAccess(entries);
    exams = FakeExamsAccess(exams: [marksExam(status: status)]);
    await tester.pumpWidget(
      wrapApp(
        FakeAuthCubit(readyAs(role, perms)),
        PaperEntryPage(
          exams: exams,
          results: results,
          students: FakeStudentsAccess([
            for (final (id, name) in [
              (resStudent1, firstName),
              (resStudent2, 'منى سعيد'),
            ])
              StudentEntry(
                StudentRow.fromJson(
                  studentJson(id, name: name, groupId: fakeGroupId),
                ),
                pending: false,
              ),
          ]),
          examId: fakeExamId,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  final first = find.byKey(const Key('mark:$resStudent1'));
  final second = find.byKey(const Key('mark:$resStudent2'));
  String shown(WidgetTester tester, Finder f) =>
      tester.widget<TextField>(f).controller!.text;

  testWidgets('a mark a line: going to the next saves it', (tester) async {
    await pump(tester);
    expect(find.text('اتسجّل 0 من 2'), findsOneWidget);
    await tester.enterText(first, '١٧٫٥');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pumpAndSettle();
    expect(results.papers, [
      {
        'studentId': resStudent1,
        'answers': <Object>[],
        'override': '17.5',
        'total': '20.00',
        'essays': false,
      },
    ]);
    await tester.enterText(second, '20');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(results.papers.last['override'], '20');
  });

  testWidgets('a long name is whole beside its mark', (tester) async {
    const name = 'عمر طارق عبد العزيز السيد';
    await pump(tester, firstName: name);
    // The letters of the test font are wider than the real ones, and so is the phone.
    tester.view.physicalSize = const Size(420, 1200);
    await tester.pumpAndSettle();
    final text = tester.renderObject<RenderParagraph>(find.text(name));
    expect(text.didExceedMaxLines, isFalse);
  });

  testWidgets('leaving a box as it was sends nothing', (tester) async {
    await pump(
      tester,
      entries: [resultEntry(resStudent1, source: 'paper', autoScore: '17.50')],
    );
    expect(find.text('اتسجّل 1 من 2'), findsOneWidget);
    expect(shown(tester, first), '17.5');
    await tester.tap(first);
    await tester.pump();
    await tester.tap(second);
    await tester.pumpAndSettle();
    expect(results.papers, isEmpty);
    // An emptied box shows the mark again: it cannot be taken back.
    await tester.enterText(first, '');
    await tester.tap(second);
    await tester.pumpAndSettle();
    expect(results.papers, isEmpty);
    expect(shown(tester, first), '17.5');
  });

  testWidgets('a mark above the total says so beside the name', (tester) async {
    await pump(tester);
    results.paperError = const ExamResultInputError('marks_exceed_exam');
    await tester.enterText(first, '25');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('markError:$resStudent1')), findsOneWidget);
    expect(find.text('أكبر من 20'), findsOneWidget);
    // Corrected: the message goes.
    results.paperError = null;
    await tester.enterText(first, '15');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('markError:$resStudent1')), findsNothing);
    expect(results.papers.single['override'], '15');
  });

  testWidgets('one button shows the marks to the families, then sends them', (
    tester,
  ) async {
    await pump(tester);
    expect(find.byKey(const Key('publishMarks')), findsNothing);
    final marked = [resultEntry(resStudent1, source: 'paper')];
    await pump(tester, entries: marked);
    await tester.tap(find.byKey(const Key('publishMarks')));
    await tester.pumpAndSettle();
    expect(exams.statuses, [(fakeExamId, ExamStatus.finished)]);
    expect(find.byKey(const Key('publishMarks')), findsNothing);
    expect(find.byKey(const Key('sendMarks')), findsOneWidget);
  });

  testWidgets('a grader enters marks but does not publish them', (
    tester,
  ) async {
    await pump(
      tester,
      role: 'assistant',
      perms: const ['view_exams', 'grade_exams'],
      entries: [resultEntry(resStudent1, source: 'paper')],
    );
    expect(second, findsOneWidget);
    expect(find.byKey(const Key('publishMarks')), findsNothing);
    expect(find.byKey(const Key('sendMarks')), findsNothing);
  });
}
