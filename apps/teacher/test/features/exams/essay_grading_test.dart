import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/repos/exam_files_repository.dart';
import 'package:mudarris_teacher/data/repos/exam_results_repository.dart';
import 'package:mudarris_teacher/data/repos/exams_repository.dart';
import 'package:mudarris_teacher/data/sync/outbox.dart';
import 'package:mudarris_teacher/features/exams/essay_grading_page.dart';
import 'package:mudarris_teacher/features/exams/essay_scope.dart';
import 'package:mudarris_teacher/features/exams/exam_routes.dart';
import 'package:mudarris_teacher/features/exams/exams_list_page.dart';

import '../../support/exam_shell.dart';
import '../../support/fake_auth_cubit.dart';
import '../../support/fake_exam_results.dart';
import '../../support/fake_exams.dart';
import '../../support/fake_results.dart';
import '../../support/fake_students.dart';
import '../../support/ffi_db_opener.dart';
import '../../support/pump_app.dart';

const _grader = ['view_exams', 'view_results', 'grade_exams'];

ExamFileQuestion q(String id, int pos, {bool cancelled = false}) =>
    ExamFileQuestion.fromJson(
      fileQuestion(
        id,
        pos,
        type: 'essay',
        marks: '10.00',
        cancelled: cancelled,
      ),
    );

Map<String, dynamic> answer(
  String qid, {
  String text = 'إجابة',
  List<String> photos = const [],
}) => {
  'questionId': qid,
  'textAnswer': text,
  'photoIds': photos,
  'awardedMarks': null,
  'feedback': null,
};

void main() {
  group('essaysFor (grader scoping)', () {
    final all = [q(resQ1, 1), q(resQ2, 2), q(resQ3, 3, cancelled: true)];

    List<String> ids(
      List<EssayGrader> graders, {
      String user = 'u1',
      bool seesAll = false,
    }) => [
      for (final e in essaysFor(
        essays: all,
        graders: graders,
        userId: user,
        seesAll: seesAll,
      ))
        e.id,
    ];

    test('a grader sees only the questions assigned to them', () {
      expect(
        ids(const [
          EssayGrader(staffId: 'u1', questionIds: [resQ2]),
          EssayGrader(staffId: 'u2', questionIds: [resQ1]),
        ]),
        [resQ2],
      );
      expect(
        ids(const [
          EssayGrader(staffId: 'u1', questionIds: [resQ2]),
          EssayGrader(staffId: 'u2', questionIds: [resQ1]),
        ], user: 'u2'),
        [resQ1],
      );
    });

    test('whoever reads every file sees every live essay', () {
      expect(
        ids(const [
          EssayGrader(staffId: 'u2', questionIds: [resQ1]),
        ], seesAll: true),
        [resQ1, resQ2],
      );
    });

    test('no graders named: nobody is scoped; an empty entry: all', () {
      expect(ids(const []), [resQ1, resQ2]);
      expect(ids(const [EssayGrader(staffId: 'u1', questionIds: [])]), [
        resQ1,
        resQ2,
      ]);
    });

    test('graders named and the user is not one: none (fails closed)', () {
      expect(
        ids(const [
          EssayGrader(staffId: 'u2', questionIds: [resQ1]),
        ]),
        isEmpty,
      );
    });

    test('a cancelled essay is never offered, even when assigned', () {
      expect(
        ids(const [
          EssayGrader(staffId: 'u1', questionIds: [resQ3, resQ1]),
        ]),
        [resQ1],
      );
    });
  });

  group('essay page', () {
    late FakeExamResultsAccess results;
    late FakeExamsAccess exams;
    late FakeExamFilesAccess files;

    setUp(() {
      results = FakeExamResultsAccess([
        resultEntry(
          resStudent1,
          essaysTotal: 2,
          answers: [
            answer(resQ1, text: 'جواب أحمد'),
            answer(resQ2, text: 'جواب أحمد ٢'),
          ],
        ),
        resultEntry(
          resStudent2,
          essaysTotal: 2,
          answers: [
            answer(resQ1, text: 'جواب منى', photos: [resQ3]),
          ],
        ),
      ]);
      files = FakeExamFilesAccess(
        essaysFile: buildFile('essays', [
          fileQuestion(resQ1, 1, type: 'essay', marks: '10.00'),
          fileQuestion(resQ2, 2, type: 'essay', marks: '5.00'),
        ]),
      );
    });

    Future<void> pump(
      WidgetTester tester, {
      String role = 'assistant',
      List<String> perms = _grader,
      List<Map<String, dynamic>> graders = const [],
    }) async {
      tallScreen(tester);
      exams = FakeExamsAccess(
        exams: [
          ExamEntry(
            ExamRow.fromJson(
              examJson(fakeExamId, status: 'finished', graders: graders),
            ),
            pending: false,
          ),
        ],
      );
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs(role, perms)),
          EssayGradingPage(
            exams: exams,
            results: results,
            files: files,
            examId: fakeExamId,
            students: FakeStudentsAccess([
              roster(resStudent1, 'أحمد علي'),
              roster(resStudent2, 'منى سعيد'),
            ]),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Set<String> chips() => {
      for (final id in [resQ1, resQ2])
        if (find.byKey(Key('essayQ:$id')).evaluate().isNotEmpty) id,
    };

    Finder inCard(String studentId, String key) => find.descendant(
      of: find.byKey(Key('grade:$studentId')),
      matching: find.byKey(Key(key)),
    );

    testWidgets('a grader sees only their assigned question', (tester) async {
      await pump(
        tester,
        graders: [
          {
            'staffId': 'u1',
            'questionIds': [resQ2],
          },
          {
            'staffId': 'u2',
            'questionIds': [resQ1],
          },
        ],
      );
      expect(chips(), {resQ2});
      expect(find.text('الدرجة: 5.00'), findsOneWidget);
      expect(find.text('جواب أحمد ٢'), findsOneWidget);
      expect(find.text('جواب منى'), findsNothing);
    });

    testWidgets('the owner sees every essay question whatever the list', (
      tester,
    ) async {
      await pump(
        tester,
        role: 'owner',
        graders: [
          {
            'staffId': 'u2',
            'questionIds': [resQ1],
          },
        ],
      );
      expect(chips(), {resQ1, resQ2});
    });

    testWidgets(
      'a grader who is not on the named list gets a clear empty page',
      (tester) async {
        await pump(
          tester,
          graders: [
            {
              'staffId': 'u2',
              'questionIds': [resQ1],
            },
          ],
        );
        expect(chips(), isEmpty);
        expect(find.byKey(const Key('noEssays')), findsOneWidget);
      },
    );

    testWidgets('without grade_exams nothing is shown (fails closed)', (
      tester,
    ) async {
      await pump(tester, perms: const ['view_exams', 'view_results']);
      expect(chips(), isEmpty);
      expect(find.byKey(const Key('saveGrade')), findsNothing);
      expect(files.calls, isEmpty);
    });

    testWidgets('typed Arabic digits reach the repository normalised', (
      tester,
    ) async {
      await pump(tester, role: 'owner');
      await tester.enterText(inCard(resStudent1, 'marksField'), '٧٫٥');
      await tester.enterText(inCard(resStudent1, 'noteField'), 'ممتاز');
      await tester.tap(inCard(resStudent1, 'saveGrade'));
      await tester.pumpAndSettle();
      expect(results.graded.single, {
        'studentId': resStudent1,
        'questionId': resQ1,
        'marksText': '7.5',
        'max': '10.00',
        'feedback': 'ممتاز',
      });
    });

    testWidgets('a refused grade shows the Arabic message under the field', (
      tester,
    ) async {
      results.gradeError = const ExamResultInputError('marks_exceed_question');
      await pump(tester, role: 'owner');
      await tester.enterText(inCard(resStudent1, 'marksField'), '10.5');
      await tester.tap(inCard(resStudent1, 'saveGrade'));
      await tester.pumpAndSettle();
      expect(
        find.text(errorMessageAr('marks_exceed_question')),
        findsOneWidget,
      );
      expect(results.graded, isEmpty);
    });

    testWidgets('an unexpected failure shows the generic line', (tester) async {
      results.gradeError = StateError('x');
      await pump(tester, role: 'owner');
      await tester.enterText(inCard(resStudent1, 'marksField'), '1');
      await tester.tap(inCard(resStudent1, 'saveGrade'));
      await tester.pumpAndSettle();
      expect(find.text(kGenericErrorAr), findsOneWidget);
    });

    testWidgets('a graded answer is prefilled; photo urls are fetched once', (
      tester,
    ) async {
      results.entries = [
        resultEntry(
          resStudent1,
          essaysTotal: 1,
          essaysGraded: 1,
          answers: [
            {
              ...answer(resQ1, text: 'جواب أحمد'),
              'awardedMarks': '7.50',
              'feedback': 'جيد',
            },
          ],
        ),
        results.entries.last,
      ];
      await pump(tester, role: 'owner');
      expect(find.text('اتصحح 7.50'), findsOneWidget);
      final field = tester.widget<TextField>(
        find.descendant(
          of: inCard(resStudent1, 'marksField'),
          matching: find.byType(TextField),
        ),
      );
      expect(field.controller!.text, '7.50');
      expect(files.photoCalls, hasLength(1));
      expect(files.photoCalls.single.single.photoId, resQ3);
    });

    testWidgets(
      'a grader before the exam is finished gets the finished message',
      (tester) async {
        files.essaysError = const EssaysNotAvailableYet();
        await pump(tester, role: 'owner');
        expect(find.textContaining('ينتهي'), findsWidgets);
        expect(find.byKey(const Key('retryEssays')), findsOneWidget);
        files.essaysError = null;
        await tester.tap(find.byKey(const Key('retryEssays')));
        await tester.pumpAndSettle();
        expect(chips(), {resQ1, resQ2});
      },
    );

    testWidgets('other failures use their own Arabic line', (tester) async {
      files.essaysError = const ExamFileIntegrityError('x');
      await pump(tester, role: 'owner');
      expect(
        find.text(examFilesErrorAr(const ExamFileIntegrityError('x'))),
        findsOneWidget,
      );
      expect(find.textContaining('ينتهي'), findsNothing);
    });
  });

  group('with the real repository and outbox', () {
    // sqflite does real I/O: every database call and wait runs in runAsync.
    testWidgets('٧٫٥ typed in the field is queued as "7.50"', (tester) async {
      tallScreen(tester);
      final db = (await tester.runAsync(() => FfiDbOpener().open('t1')))!;
      addTearDown(() => db.close());
      final outbox = Outbox(db);
      final repo = ExamResultsRepository(db: db, outbox: outbox);
      await tester.runAsync(
        () => seedResult(
          db,
          resultJson(
            resStudent1,
            essaysTotal: 1,
            answers: [answer(resQ1, text: 'جواب أحمد')],
          ),
        ),
      );
      Future<void> settle() async {
        for (var i = 0; i < 4; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 40)),
          );
          await tester.pump();
        }
      }

      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs('owner')),
          EssayGradingPage(
            exams: FakeExamsAccess(
              exams: [
                ExamEntry(
                  ExamRow.fromJson(examJson(fakeExamId, status: 'finished')),
                  pending: false,
                ),
              ],
            ),
            results: repo,
            files: FakeExamFilesAccess(
              essaysFile: buildFile('essays', [
                fileQuestion(resQ1, 1, type: 'essay', marks: '10.00'),
              ]),
            ),
            examId: fakeExamId,
          ),
        ),
      );
      await settle();
      await tester.enterText(find.byKey(const Key('marksField')), '٧٫٥');
      await tester.tap(find.byKey(const Key('saveGrade')));
      await settle();
      final cmd = (await tester.runAsync(outbox.pending))!.single;
      expect(cmd.type, 'essay.grade');
      expect(cmd.payloadMap['marks'], '7.50');
      expect(cmd.payloadMap['questionId'], resQ1);
    });
  });

  group('under the real router shell', () {
    late FakeExamResultsAccess results;

    setUp(() {
      results = FakeExamResultsAccess([
        resultEntry(
          resStudent1,
          essaysTotal: 1,
          answers: [answer(resQ1, text: 'جواب أحمد')],
        ),
      ]);
    });

    FakeExamFilesAccess files() => FakeExamFilesAccess(
      essaysFile: buildFile('essays', [
        fileQuestion(resQ1, 1, type: 'essay', marks: '10.00'),
      ]),
    );

    testWidgets(
      'results > essays: the entry button pushes the grading page and a '
      'grade is saved there',
      (tester) async {
        await pumpExamShell(
          tester,
          examResultsRoute(fakeExamId),
          results: results,
          files: files(),
          examList: [
            ExamEntry(
              ExamRow.fromJson(
                examJson(fakeExamId, status: 'finished', essayCount: 1),
              ),
              pending: false,
            ),
          ],
        );
        await tester.tap(find.byKey(const Key('openEssays')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('saveGrade')), findsOneWidget);
        await tester.enterText(find.byKey(const Key('marksField')), '٤٫٢٥');
        await tester.tap(find.byKey(const Key('saveGrade')));
        await tester.pumpAndSettle();
        expect(results.graded.single['marksText'], '4.25');
      },
    );

    testWidgets(
      'a deep link to /essays needs grade_exams on top of the section',
      (tester) async {
        await pumpExamShell(
          tester,
          examEssaysRoute(fakeExamId),
          results: results,
          files: files(),
          role: 'assistant',
          perms: const ['view_exams', 'view_results'],
        );
        expect(find.byKey(const Key('saveGrade')), findsNothing);
        expect(find.byType(ExamsListPage), findsOneWidget);
      },
    );

    testWidgets('a grader with the permission reaches it by deep link', (
      tester,
    ) async {
      await pumpExamShell(
        tester,
        examEssaysRoute(fakeExamId),
        results: results,
        files: files(),
        role: 'assistant',
        perms: _grader,
      );
      expect(find.byKey(const Key('saveGrade')), findsOneWidget);
    });
  });
}
