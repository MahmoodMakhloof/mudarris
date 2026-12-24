import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/repos/exam_files_repository.dart';
import 'package:mudarris_teacher/data/repos/exam_results_repository.dart';
import 'package:mudarris_teacher/data/repos/exams_repository.dart';
import 'package:mudarris_teacher/data/repos/students_repository.dart';
import 'package:mudarris_teacher/features/exams/exam_routes.dart';
import 'package:mudarris_teacher/features/exams/result_detail_page.dart';
import 'package:mudarris_teacher/features/exams/result_labels.dart';
import 'package:mudarris_teacher/features/exams/results_page.dart';
import 'package:mudarris_teacher/features/students/student_detail_page.dart';
import 'package:mudarris_teacher/features/students/student_tabs.dart';
import 'package:mudarris_teacher/features/students/tabs/exams_tab.dart';

import '../../support/exam_shell.dart';
import '../../support/fake_auth_cubit.dart';
import '../../support/fake_exam_results.dart';
import '../../support/fake_exams.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_results.dart';
import '../../support/fake_students.dart';
import '../../support/pump_app.dart';

const _viewer = ['view_exams', 'view_results'];
const _full = ['view_exams', 'view_results', 'grade_exams', 'create_exams'];

ExamEntry exam({
  String status = 'finished',
  String kind = 'online',
  int essayCount = 0,
}) => ExamEntry(
  ExamRow.fromJson(
    examJson(fakeExamId, status: status, kind: kind, essayCount: essayCount),
  ),
  pending: false,
);

ResultEntry result(
  String studentId, {
  int? rank,
  String autoScore = '8.00',
  bool pending = false,
  String source = 'online',
  int essaysTotal = 0,
  int essaysGraded = 0,
  String essayState = 'none',
  List<Map<String, dynamic>>? answers,
}) {
  final json = resultJson(
    studentId,
    source: source,
    autoScore: autoScore,
    essaysTotal: essaysTotal,
    essaysGraded: essaysGraded,
    essayState: essayState,
    answers: answers ?? <Map<String, dynamic>>[],
  );
  json['rank'] = rank;
  json['effectiveScore'] = autoScore;
  json['percentage'] = '80.00';
  return ResultEntry(ExamResultRow.fromJson(json), pending: pending);
}

void main() {
  _followUps();
  late FakeExamResultsAccess results;
  late FakeExamsAccess exams;
  late List<Uri> opened;

  setUp(() {
    opened = [];
    results = FakeExamResultsAccess([
      result(resStudent2, rank: 2, autoScore: '6.00'),
      result(resStudent1, rank: 1, autoScore: '9.00', pending: true),
    ]);
    exams = FakeExamsAccess(exams: [exam()]);
  });

  Future<void> pumpResults(
    WidgetTester tester, {
    String role = 'assistant',
    List<String> perms = _viewer,
    ExamEntry? entry,
  }) async {
    tallScreen(tester);
    if (entry != null) exams.exams = [entry];
    await tester.pumpWidget(
      wrapApp(
        FakeAuthCubit(readyAs(role, perms)),
        ResultsPage(
          exams: exams,
          results: results,
          examId: fakeExamId,
          students: FakeStudentsAccess([
            roster(resStudent1, 'أحمد علي'),
            roster(resStudent2, 'منى سعيد'),
            for (final (id, name) in [
              ('s3', 'يوسف حسن'),
              ('s4', 'كريم سمير'),
              ('s5', 'هنا علي'),
            ])
              roster(id, name),
          ]),
          profile: FakeProfileAccess(profileJson()),
          launch: (uri) async {
            opened.add(uri);
            return true;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('results page', () {
    testWidgets('one row per student, best rank first, with names and scores', (
      tester,
    ) async {
      await pumpResults(tester);
      final first = tester.getTopLeft(find.text('أحمد علي')).dy;
      final second = tester.getTopLeft(find.text('منى سعيد')).dy;
      expect(first, lessThan(second));
      expect(find.textContaining('9/10'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (w) => w is Text && w.semanticsLabel == 'الترتيب 1',
        ),
        findsOneWidget,
      );
      expect(find.text('لسه بيتزامن'), findsOneWidget);
    });

    testWidgets('the best go on the group chat, only when it is worth it', (
      tester,
    ) async {
      const wa = [..._viewer, 'send_whatsapp'];
      final button = find.byKey(const Key('sendTop'));
      // Two are not a list.
      await pumpResults(tester, perms: wa);
      expect(button, findsNothing);

      results.entries = [
        result(resStudent1, rank: 1, autoScore: '9.50'),
        result(resStudent2, rank: 1, autoScore: '9.50'),
        result('s3', rank: 3, autoScore: '7.00'),
        // Under half, and one who left: neither is named.
        ResultEntry(
          ExamResultRow.fromJson({
            ...result('s4', rank: 4, autoScore: '3.00').row.raw,
            'percentage': '30.00',
          }),
          pending: false,
        ),
        result('gone', rank: 5),
      ];
      await pumpResults(tester);
      expect(button, findsNothing, reason: 'needs send_whatsapp');
      await pumpResults(
        tester,
        perms: wa,
        entry: exam(status: 'running'),
      );
      expect(button, findsNothing, reason: 'not finished');
      await pumpResults(tester, perms: wa, entry: exam());
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(opened.single.path, '/', reason: 'the teacher picks the chat');
      expect(
        opened.single.queryParameters['text'],
        'أوائل امتحان «${exam().exam.title}»\n'
        '1. أحمد علي (9.5 من 10)\n'
        '1. منى سعيد (9.5 من 10)\n'
        '3. يوسف حسن (7 من 10)\n'
        'مبروك ليهم، والمرة الجاية الدور على الكل.\n'
        'مستر سامي',
      );

      // The places can still change while an essay waits.
      results.entries = [
        ...results.entries,
        result('s5', rank: 6, essaysTotal: 2, essaysGraded: 1),
      ];
      await pumpResults(tester, perms: wa);
      expect(button, findsNothing);
    });

    testWidgets('the summary card shows the server numbers', (tester) async {
      await pumpResults(tester);
      final card = find.byKey(const Key('summaryCard'));
      for (final percent in ['80%', '90%', '70%']) {
        expect(
          find.descendant(of: card, matching: find.text(percent)),
          findsOneWidget,
          reason: percent,
        );
      }
    });

    testWidgets('a failed summary says so and retries', (tester) async {
      results.summaryError = NetworkException('offline');
      await pumpResults(tester);
      expect(find.byKey(const Key('summaryError')), findsOneWidget);
      expect(find.text('محتاج اتصال بالإنترنت.'), findsOneWidget);
      // The list still shows from the feed.
      expect(find.text('أحمد علي'), findsOneWidget);
      results.summaryError = null;
      await tester.tap(find.byKey(const Key('retrySummary')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('summaryCard')), findsOneWidget);
      expect(results.summaryCalls, 2);
    });

    testWidgets('before the exam is finished families are told to wait', (
      tester,
    ) async {
      await pumpResults(tester, entry: exam(status: 'running'));
      expect(find.byKey(const Key('notFinishedNote')), findsOneWidget);
      await pumpResults(tester, entry: exam());
      expect(find.byKey(const Key('notFinishedNote')), findsNothing);
    });

    testWidgets('paper and pending-essay rows are labelled', (tester) async {
      results.entries = [
        result(resStudent1, source: 'paper'),
        result(
          resStudent2,
          essaysTotal: 2,
          essaysGraded: 1,
          essayState: 'pending',
        ),
      ];
      await pumpResults(tester);
      expect(find.text('ورقي'), findsOneWidget);
      expect(find.text('مقالي'), findsOneWidget);
    });

    testWidgets('without view_results nothing is shown or requested', (
      tester,
    ) async {
      await pumpResults(tester, perms: const ['view_exams']);
      expect(find.text('أحمد علي'), findsNothing);
      expect(find.byKey(const Key('summaryCard')), findsNothing);
      expect(results.summaryCalls, 0);
    });

    testWidgets('grading entries and approve follow their permissions', (
      tester,
    ) async {
      results.entries = [
        result(
          resStudent1,
          essaysTotal: 1,
          essaysGraded: 1,
          essayState: 'pending',
        ),
      ];
      final withEssays = exam(kind: 'paper', essayCount: 1);
      await pumpResults(tester, perms: _viewer, entry: withEssays);
      expect(find.byKey(const Key('openPaper')), findsNothing);
      expect(find.byKey(const Key('openEssays')), findsNothing);
      expect(find.byKey(const Key('approveReady')), findsNothing);
      await pumpResults(
        tester,
        perms: const [..._viewer, 'grade_exams'],
        entry: withEssays,
      );
      expect(find.byKey(const Key('openPaper')), findsOneWidget);
      expect(find.byKey(const Key('openEssays')), findsOneWidget);
      expect(find.byKey(const Key('approveReady')), findsNothing);
      await pumpResults(
        tester,
        perms: const [..._viewer, 'create_exams'],
        entry: withEssays,
      );
      expect(find.byKey(const Key('approveReady')), findsOneWidget);
      expect(find.text('اعتماد الجاهز (1)'), findsOneWidget);
    });

    testWidgets('only fully graded, unapproved essay results count as ready', (
      tester,
    ) async {
      results.entries = [
        result(
          resStudent1,
          essaysTotal: 2,
          essaysGraded: 1,
          essayState: 'pending',
        ),
        result(
          resStudent2,
          essaysTotal: 2,
          essaysGraded: 2,
          essayState: 'approved',
        ),
      ];
      await pumpResults(tester, perms: _full);
      expect(find.byKey(const Key('approveReady')), findsNothing);
    });
  });

  group('result detail page', () {
    Future<void> pumpDetail(
      WidgetTester tester, {
      String role = 'assistant',
      List<String> perms = _viewer,
      FakeExamFilesAccess? files,
    }) async {
      tallScreen(tester);
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs(role, perms)),
          ResultDetailPage(
            exams: exams,
            results: results,
            examId: fakeExamId,
            studentId: resStudent1,
            students: FakeStudentsAccess([roster(resStudent1, 'أحمد علي')]),
            files: files,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('shows the totals', (tester) async {
      await pumpDetail(tester);
      expect(find.text('أحمد علي'), findsOneWidget);
      expect(find.text('9/10'), findsOneWidget);
      expect(find.text('90%'), findsNothing);
      expect(find.text('80%'), findsOneWidget);
    });

    testWidgets('a student without a result gets a clear empty state', (
      tester,
    ) async {
      results.entries = [];
      await pumpDetail(tester);
      expect(find.text('الطالب ده مالوش نتيجة'), findsOneWidget);
    });

    testWidgets('without view_results nothing is shown', (tester) async {
      await pumpDetail(tester, perms: const ['view_exams']);
      expect(find.byKey(const Key('totals')), findsNothing);
    });

    testWidgets(
      'the bonus button needs grade_exams, approve needs create_exams',
      (tester) async {
        results.entries = [
          result(
            resStudent1,
            essaysTotal: 1,
            essaysGraded: 1,
            essayState: 'pending',
          ),
        ];
        await pumpDetail(tester);
        expect(find.byKey(const Key('setBonus')), findsNothing);
        expect(find.byKey(const Key('approveOne')), findsNothing);
        await pumpDetail(tester, perms: _full);
        expect(find.byKey(const Key('setBonus')), findsOneWidget);
        expect(find.byKey(const Key('approveOne')), findsOneWidget);
        results.entries = [
          result(
            resStudent1,
            essaysTotal: 1,
            essaysGraded: 1,
            essayState: 'approved',
          ),
        ];
        await pumpDetail(tester, perms: _full);
        expect(find.byKey(const Key('approveOne')), findsNothing);
      },
    );

    testWidgets('approving sends the one student', (tester) async {
      results.entries = [
        result(
          resStudent1,
          essaysTotal: 1,
          essaysGraded: 1,
          essayState: 'pending',
        ),
      ];
      await pumpDetail(tester, perms: _full);
      await tester.tap(find.byKey(const Key('approveOne')));
      await tester.pumpAndSettle();
      expect(results.approvals.single.$1, fakeExamId);
      expect(results.approvals.single.$2, [resStudent1]);
    });

    testWidgets('answers show with question text from the local files; '
        'correctness only when the feed has it', (tester) async {
      results.entries = [
        result(
          resStudent1,
          answers: [
            {
              'questionId': resQ1,
              'selectedOption': 1,
              'photoIds': <String>[],
              'isCorrect': true,
              'awardedMarks': '2.00',
            },
            {
              'questionId': resQ2,
              'selectedOption': 2,
              'photoIds': <String>[],
              'isCorrect': null,
              'awardedMarks': null,
            },
          ],
        ),
      ];
      final files = FakeExamFilesAccess(
        questionsFile: buildFile('questions', [
          fileQuestion(resQ1, 1),
          fileQuestion(resQ2, 2),
        ]),
      );
      await pumpDetail(tester, files: files);
      expect(find.text('نص السؤال 1'), findsOneWidget);
      expect(find.text('نص السؤال 2'), findsOneWidget);
      expect(find.text('صح'), findsOneWidget);
      expect(find.text('غلط'), findsNothing);
      expect(files.calls.where((c) => c.startsWith('local')), isNotEmpty);
      expect(files.calls.where((c) => !c.startsWith('local')), isEmpty);
    });

    testWidgets('a wrong answer has the right one beside it, and a question '
        'left blank is on the page', (tester) async {
      results.entries = [
        result(
          resStudent1,
          answers: [
            {
              'questionId': resQ1,
              'selectedOption': 1,
              'photoIds': <String>[],
              'isCorrect': false,
              'awardedMarks': '0.00',
            },
          ],
        ),
      ];
      await pumpDetail(
        tester,
        files: FakeExamFilesAccess(
          questionsFile: buildFile('questions', [
            fileQuestion(resQ1, 1)..['correctOptions'] = [3],
            fileQuestion(resQ2, 2),
          ]),
        ),
      );
      final first = find.byKey(const Key('answer:$resQ1'));
      Finder inFirst(String s) =>
          find.descendant(of: first, matching: find.text(s));
      expect(inFirst('خيار 2'), findsOneWidget);
      expect(inFirst('غلط'), findsOneWidget);
      expect(inFirst('خيار 4'), findsOneWidget);
      expect(find.byKey(const Key('right:$resQ1')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('answer:$resQ2')),
          matching: find.text('ما اتحلّش'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a file that is only on the server is fetched; refused, the '
        'answers show by number', (tester) async {
      results.entries = [
        result(
          resStudent1,
          answers: [
            {'questionId': resQ1, 'selectedOption': 0, 'photoIds': <String>[]},
          ],
        ),
      ];
      final files = FakeExamFilesAccess(
        questionsFile: buildFile('questions', [fileQuestion(resQ1, 1)]),
      )..localMissing = true;
      await pumpDetail(tester, files: files);
      expect(files.calls, contains('questions'));
      expect(find.text('خيار 1'), findsOneWidget);
    });

    testWidgets('without the files on the device the answers show by number', (
      tester,
    ) async {
      results.entries = [
        result(
          resStudent1,
          answers: [
            {
              'questionId': resQ1,
              'selectedOption': 0,
              'photoIds': <String>[],
              'isCorrect': null,
            },
          ],
        ),
      ];
      await pumpDetail(tester, files: FakeExamFilesAccess());
      expect(find.text('سؤال 1'), findsOneWidget);
      expect(find.text('الاختيار أ'), findsOneWidget);
    });
  });

  group('exams tab on the student', () {
    Future<void> pumpHost(
      WidgetTester tester, {
      required List<String> perms,
      String role = 'assistant',
    }) async {
      tallScreen(tester);
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs(role, perms)),
          StudentDetailPage(
            students: FakeStudentsAccess([
              StudentEntry(
                StudentRow.fromJson(
                  studentJson(resStudent1, groupId: fakeGroupId),
                ),
                pending: false,
              ),
            ]),
            studentId: resStudent1,
            tabs: kStudentTabs,
            examResults: results,
            exams: exams,
            profile: FakeProfileAccess(profileJson()),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    test('registered with view_results (fails closed on anything else)', () {
      expect(examsTab.id, 'exams');
      expect(examsTab.permission, 'view_results');
    });

    testWidgets('hidden without view_results', (tester) async {
      await pumpHost(tester, perms: const ['view_students', 'view_exams']);
      expect(find.text('الامتحانات'), findsNothing);
    });

    testWidgets('lists the student results with the exam title', (
      tester,
    ) async {
      await pumpHost(tester, perms: const ['view_students', ..._viewer]);
      await tester.tap(find.text('الامتحانات'));
      await tester.pumpAndSettle();
      expect(find.text('امتحان الشهر'), findsOneWidget);
      expect(find.textContaining('9/10'), findsOneWidget);
    });

    testWidgets('no results is an empty state', (tester) async {
      results.entries = [];
      await pumpHost(tester, perms: const ['view_students', ..._viewer]);
      await tester.tap(find.text('الامتحانات'));
      await tester.pumpAndSettle();
      expect(find.text('مفيش نتايج امتحانات'), findsOneWidget);
    });

    testWidgets('the tab body itself fails closed', (tester) async {
      tallScreen(tester);
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs('assistant', const ['view_students'])),
          ExamsTab(
            ctx: StudentTabContext(
              student: StudentRow.fromJson(studentJson(resStudent1)),
              students: FakeStudentsAccess(),
              examResults: results,
              exams: exams,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('امتحان الشهر'), findsNothing);
    });
  });

  group('under the real router shell', () {
    Future<ExamShell> pump(
      WidgetTester tester,
      String location, {
      String role = 'owner',
      List<String> perms = const [],
      FakeExamFilesAccess? files,
      ExamEntry? entry,
    }) => pumpExamShell(
      tester,
      location,
      results: results,
      files: files,
      examList: [entry ?? exam()],
      role: role,
      perms: perms,
    );

    testWidgets('control > results > detail: taps push the pages', (
      tester,
    ) async {
      await pump(tester, examRoute(fakeExamId));
      await tester.tap(find.byKey(const Key('openResults')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('summaryCard')), findsOneWidget);
      await tester.tap(find.byKey(const Key('result:$resStudent1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('totals')), findsOneWidget);
    });

    testWidgets('approving the ready results asks first; the dialog closes on '
        'its own context', (tester) async {
      results.entries = [
        result(
          resStudent1,
          essaysTotal: 1,
          essaysGraded: 1,
          essayState: 'pending',
        ),
        result(
          resStudent2,
          essaysTotal: 1,
          essaysGraded: 0,
          essayState: 'pending',
        ),
      ];
      await pump(tester, examResultsRoute(fakeExamId));
      await tester.tap(find.byKey(const Key('approveReady')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('confirmApprove')), findsOneWidget);
      // Cancel: nothing sent, the page stays.
      await tester.tap(find.text('إلغاء'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('confirmApprove')), findsNothing);
      expect(results.approvals, isEmpty);
      expect(find.byKey(const Key('approveReady')), findsOneWidget);
      await tester.tap(find.byKey(const Key('approveReady')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmApprove')));
      await tester.pumpAndSettle();
      expect(results.approvals.single.$1, fakeExamId);
      expect(results.approvals.single.$2, [resStudent1]);
      expect(find.byKey(const Key('confirmApprove')), findsNothing);
      expect(find.byKey(const Key('summaryCard')), findsOneWidget);
    });

    testWidgets('the bonus dialog: Arabic digits go in, cancel and save close '
        'it on its own context', (tester) async {
      await pump(tester, examResultRoute(fakeExamId, resStudent1));
      await tester.tap(find.byKey(const Key('setBonus')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bonusField')), findsOneWidget);
      await tester.tap(find.text('إلغاء'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bonusField')), findsNothing);
      expect(results.bonuses, isEmpty);
      expect(find.byKey(const Key('totals')), findsOneWidget);

      await tester.tap(find.byKey(const Key('setBonus')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('bonusField')), '٢٫٥');
      await tester.tap(find.byKey(const Key('saveBonus')));
      await tester.pumpAndSettle();
      expect(results.bonuses.single, (fakeExamId, resStudent1, '2.5'));
      expect(find.byKey(const Key('bonusField')), findsNothing);
      expect(find.byKey(const Key('totals')), findsOneWidget);
    });

    testWidgets('a result is sent to the parent with its exam and its score', (
      tester,
    ) async {
      await pump(tester, examResultRoute(fakeExamId, resStudent1));
      final send = find.byKey(const Key('sendResult'));
      await tester.ensureVisible(send);
      await tester.pumpAndSettle();
      await tester.tap(send);
      await tester.pumpAndSettle();
      final text = tester
          .widget<TextField>(
            find.descendant(
              of: find.byKey(const Key('messageText')),
              matching: find.byType(TextField),
              matchRoot: true,
            ),
          )
          .controller!
          .text;
      expect(text, contains('أحمد علي'));
      expect(text, contains('9/10'));
    });

    testWidgets(
      'a negative or malformed bonus is refused inside the dialog (R9)',
      (tester) async {
        await pump(tester, examResultRoute(fakeExamId, resStudent1));
        await tester.tap(find.byKey(const Key('setBonus')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('bonusField')), '-1');
        await tester.tap(find.byKey(const Key('saveBonus')));
        await tester.pumpAndSettle();
        expect(find.textContaining('بالسالب'), findsOneWidget);
        expect(find.byKey(const Key('bonusField')), findsOneWidget);
        await tester.enterText(find.byKey(const Key('bonusField')), 'abc');
        await tester.tap(find.byKey(const Key('saveBonus')));
        await tester.pumpAndSettle();
        expect(find.text(errorMessageAr('validation_failed')), findsOneWidget);
        expect(results.bonuses, isEmpty);
      },
    );

    testWidgets(
      'a repository refusal shows its Arabic line and keeps the page',
      (tester) async {
        results.bonusError = const ExamResultInputError('validation_failed');
        await pump(tester, examResultRoute(fakeExamId, resStudent1));
        await tester.tap(find.byKey(const Key('setBonus')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('bonusField')), '1');
        await tester.tap(find.byKey(const Key('saveBonus')));
        await tester.pumpAndSettle();
        expect(find.text(errorMessageAr('validation_failed')), findsOneWidget);
        expect(find.byKey(const Key('totals')), findsOneWidget);
      },
    );

    testWidgets('nested results routes match by section prefix', (
      tester,
    ) async {
      // view_exams alone: the section opens, the nested results page does not.
      await pump(
        tester,
        examResultsRoute(fakeExamId),
        role: 'assistant',
        perms: const ['view_exams'],
      );
      expect(find.byKey(const Key('summaryCard')), findsNothing);
      expect(find.byType(ResultsPage), findsNothing);
      await pump(
        tester,
        examResultRoute(fakeExamId, resStudent1),
        role: 'assistant',
        perms: const ['view_exams'],
      );
      expect(find.byType(ResultDetailPage), findsNothing);
      await pump(
        tester,
        examResultRoute(fakeExamId, resStudent1),
        role: 'assistant',
        perms: _viewer,
      );
      expect(find.byType(ResultDetailPage), findsOneWidget);
    });

    testWidgets(
      'the control page shows the results entry only to view_results',
      (tester) async {
        await pump(
          tester,
          examRoute(fakeExamId),
          role: 'assistant',
          perms: const ['view_exams'],
        );
        expect(find.byKey(const Key('openResults')), findsNothing);
      },
    );
  });

  test('every result rejection code has its own Arabic message (P3-26j)', () {
    for (final code in [
      'exam_locked',
      'result_not_found',
      'not_an_essay',
      'marks_exceed_question',
      'marks_exceed_exam',
      'result_is_online',
      'typed_score_with_essays',
    ]) {
      expect(kErrorMessagesAr.containsKey(code), isTrue, reason: code);
      expect(errorMessageAr(code), isNot(kGenericErrorAr), reason: code);
      expect(kCommandRejectionCodes, contains(code));
    }
  });

  test('the finished-only essays message is Arabic and mentions finishing', () {
    expect(examFilesErrorAr(const EssaysNotAvailableYet()), contains('يخلص'));
    expect(
      examFilesErrorAr(
        const ApiException(status: 404, code: 'not_found', message: 'x'),
      ),
      errorMessageAr('not_found'),
    );
    expect(examFilesErrorAr(StateError('x')), kGenericErrorAr);
  });
}

void _followUps() {
  group('result labels (follow-ups a and b)', () {
    ExamResultRow row({
      String source = 'paper',
      String total = '0.00',
      String eff = '0.00',
      String pct = '0.00',
      int essaysTotal = 0,
      int essaysGraded = 0,
      String essayState = 'none',
      String? approvedAt,
      String status = 'submitted',
    }) {
      final j = resultJson(
        resStudent1,
        source: source,
        total: total,
        essaysTotal: essaysTotal,
        essaysGraded: essaysGraded,
        essayState: essayState,
      );
      j['effectiveScore'] = eff;
      j['percentage'] = pct;
      j['approvedAt'] = approvedAt;
      j['status'] = status;
      return ExamResultRow.fromJson(j);
    }

    test('a result without essays waits for nobody', () {
      expect(readyToApprove(row(source: 'online', total: '10.00')), isFalse);
    });

    test(
      'an essay result re-opened after an earlier approval is ready again',
      () {
        // The server never clears approved_at; essayState decides for essays.
        expect(
          readyToApprove(
            row(
              source: 'online',
              total: '10.00',
              essaysTotal: 2,
              essaysGraded: 2,
              essayState: 'pending',
              approvedAt: '2026-12-01T10:00:00.000Z',
            ),
          ),
          isTrue,
        );
        expect(
          readyToApprove(
            row(
              source: 'online',
              total: '10.00',
              essaysTotal: 2,
              essaysGraded: 2,
              essayState: 'approved',
              approvedAt: '2026-12-01T10:00:00.000Z',
            ),
          ),
          isFalse,
        );
      },
    );

    test('a result still in progress is not ready', () {
      expect(
        readyToApprove(
          row(source: 'online', total: '10.00', status: 'in_progress'),
        ),
        isFalse,
      );
    });

    test('essay results keep their rule', () {
      expect(
        readyToApprove(
          row(
            source: 'online',
            total: '10.00',
            essaysTotal: 2,
            essaysGraded: 1,
            essayState: 'pending',
          ),
        ),
        isFalse,
      );
      expect(
        readyToApprove(
          row(
            source: 'online',
            total: '10.00',
            essaysTotal: 2,
            essaysGraded: 2,
            essayState: 'pending',
          ),
        ),
        isTrue,
      );
    });

    test('a pending paper row with an unknown total never shows 0', () {
      expect(resultSummaryLine(row()), '—');
      expect(scoreLine(row()), '—');
      expect(resultSummaryLine(row(eff: '7.50')), '7.5');
      expect(
        resultSummaryLine(row(total: '10.00', eff: '7.50', pct: '75.00')),
        '7.5/10 (75%)',
      );
      expect(
        resultSummaryLine(
          row(source: 'online', total: '10.00', eff: '0.00', pct: '0.00'),
        ),
        '0/10 (0%)',
      );
    });
  });
}
