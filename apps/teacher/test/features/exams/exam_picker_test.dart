import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/app/app.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/data/repos/exams_repository.dart';
import 'package:mudarris_teacher/features/exams/exam_questions_picker.dart';
import 'package:mudarris_teacher/features/exams/exam_routes.dart';
import 'package:mudarris_teacher/features/question_bank/question_form_page.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_exams.dart';
import '../../support/fake_groups.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_question_bank.dart';
import '../../support/fake_results.dart';
import '../../support/fake_staff.dart';
import '../../support/fake_students.dart';
import '../../support/fake_sync.dart';
import '../../support/pump_app.dart';

const kWarning = 'أي تصحيح قديم لمفتاح الإجابة هيتلغي';
const _q = [
  '00000000-0000-4000-8000-0000000000b1',
  '00000000-0000-4000-8000-0000000000b2',
  '00000000-0000-4000-8000-0000000000b3',
  '00000000-0000-4000-8000-0000000000b4',
];

FakeQuestionBankAccess bank() => FakeQuestionBankAccess(
  questions: [
    questionEntry(_q[0], text: 'السؤال الأول'),
    questionEntry(_q[1], text: 'السؤال الثاني', type: 'numeric'),
    questionEntry(_q[2], text: 'السؤال الثالث', type: 'essay'),
    questionEntry(_q[3], text: 'سؤال رابع'),
  ],
);

Future<FakeExamsAccess> pumpPicker(
  WidgetTester tester, {
  String status = 'draft',
  List<ExamQuestionPick>? picks,
  bool regraded = false,
  int questionCount = 0,
  String role = 'owner',
  List<String> perms = const [],
  Random? random,
  FakeExamFilesAccess? files,
}) async {
  tallScreen(tester);
  final exams = FakeExamsAccess(
    exams: [
      examEntry(fakeExamId, status: status, questionCount: questionCount),
    ],
    picks: picks,
    regraded: regraded,
  );
  await tester.pumpWidget(
    wrapApp(
      FakeAuthCubit(readyAs(role, perms)),
      ExamQuestionsPicker(
        exams: exams,
        bank: bank(),
        examId: fakeExamId,
        random: random,
        files: files,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return exams;
}

Finder field(String key) =>
    find.descendant(of: find.byKey(Key(key)), matching: find.byType(TextField));

void main() {
  group('the regrade warning', () {
    testWidgets('shown verbatim when the exam has regrade history', (
      tester,
    ) async {
      await pumpPicker(tester, regraded: true);
      expect(find.text(kWarning), findsOneWidget);
    });

    testWidgets('absent without regrade history', (tester) async {
      await pumpPicker(tester, regraded: false);
      expect(find.text(kWarning), findsNothing);
    });
  });

  group('the server snapshot (another device)', () {
    ExamQuestionFile snap(List<Map<String, dynamic>> qs) =>
        buildFile('questions', qs, examId: fakeExamId);
    String qid(int i) => examQuestionId(fakeExamId, _q[i]);
    // The bank rows of `bank()`: mcq key [3]; numeric accepted ['4'].
    Map<String, dynamic> fq(
      int i,
      int pos, {
      String type = 'mcq',
      bool cancelled = false,
      bool isBonus = false,
      String marks = '2.00',
    }) => fileQuestion(
      qid(i),
      pos,
      type: type,
      cancelled: cancelled,
      isBonus: isBonus,
      marks: marks,
    );

    Map<String, dynamic> sameKey(Map<String, dynamic> q) => {
      ...q,
      if (q['type'] == 'mcq') 'correctOptions': [3],
      if (q['type'] == 'numeric') 'acceptedAnswers': ['4'],
    };

    testWidgets('a cancelled question made elsewhere shows the warning', (
      tester,
    ) async {
      final files = FakeExamFilesAccess(
        questionsFile: snap([sameKey(fq(0, 1, cancelled: true))]),
      );
      await pumpPicker(
        tester,
        questionCount: 1,
        regraded: false,
        picks: null,
        files: files,
      );
      expect(find.text(kWarning), findsOneWidget);
    });

    testWidgets('a changed key made elsewhere shows the warning', (
      tester,
    ) async {
      // The bank key is [3]; the snapshot carries [1] (fileQuestion default).
      final files = FakeExamFilesAccess(questionsFile: snap([fq(0, 1)]));
      await pumpPicker(tester, questionCount: 1, files: files);
      expect(find.text(kWarning), findsOneWidget);
    });

    testWidgets('an untouched snapshot has no warning', (tester) async {
      final files = FakeExamFilesAccess(
        questionsFile: snap([sameKey(fq(0, 1))]),
      );
      await pumpPicker(tester, questionCount: 1, files: files);
      expect(find.text(kWarning), findsNothing);
    });

    testWidgets('picks, marks, bonus and order come from the snapshot, not '
        'the stale local prefs', (tester) async {
      final files = FakeExamFilesAccess(
        questionsFile: snap([
          sameKey(fq(2, 1, type: 'essay', marks: '3.00')),
          sameKey(fq(0, 2, isBonus: true)),
        ]),
      );
      final exams = await pumpPicker(
        tester,
        questionCount: 2,
        picks: [ExamQuestionPick(_q[3])],
        files: files,
      );
      expect(find.byKey(const Key('unknownPicks')), findsNothing);
      expect(
        tester.widget<Checkbox>(find.byKey(Key('pick:${_q[3]}'))).value,
        isFalse,
      );
      await tester.tap(find.byKey(const Key('saveQuestions')));
      await tester.pumpAndSettle();
      final picks = exams.setQuestionsCalls.single.$2;
      expect([for (final p in picks) p.bankQuestionId], [_q[2], _q[0]]);
      expect(picks[0].marks, const Marks(300));
      expect(picks[1].bonus, isTrue);
    });

    testWidgets('a snapshot question missing from the bank says so', (
      tester,
    ) async {
      final files = FakeExamFilesAccess(
        questionsFile: snap([
          sameKey(fq(0, 1)),
          fileQuestion(
            examQuestionId(fakeExamId, '00000000-0000-4000-8000-0000000000b9'),
            2,
          ),
        ]),
      );
      await pumpPicker(tester, questionCount: 2, files: files);
      expect(find.byKey(const Key('unknownPicks')), findsOneWidget);
    });

    testWidgets('an unfetchable file falls back to the local prefs', (
      tester,
    ) async {
      final files = FakeExamFilesAccess()
        ..questionsError = NetworkException('down');
      await pumpPicker(
        tester,
        questionCount: 1,
        regraded: true,
        picks: [ExamQuestionPick(_q[1], marks: const Marks(300))],
        files: files,
      );
      expect(find.text(kWarning), findsOneWidget);
      expect(
        tester.widget<Checkbox>(find.byKey(Key('pick:${_q[1]}'))).value,
        isTrue,
      );
    });

    testWidgets('a draft with no questions never asks the server', (
      tester,
    ) async {
      final files = FakeExamFilesAccess();
      await pumpPicker(tester, files: files);
      expect(files.calls, isEmpty);
    });
  });

  group('picking', () {
    testWidgets('picks go out in the order chosen, with marks and bonus', (
      tester,
    ) async {
      final exams = await pumpPicker(tester);
      await tester.tap(find.byKey(Key('pick:${_q[2]}')));
      await tester.pump();
      await tester.tap(find.byKey(Key('pick:${_q[0]}')));
      await tester.pump();
      await tester.enterText(field('marks:${_q[2]}'), '2.5');
      await tester.tap(find.byKey(Key('bonus:${_q[0]}')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('saveQuestions')));
      await tester.pumpAndSettle();
      final (id, picks) = exams.setQuestionsCalls.single;
      expect(id, fakeExamId);
      expect([for (final p in picks) p.bankQuestionId], [_q[2], _q[0]]);
      expect(picks[0].marks, const Marks(250));
      expect(picks[0].bonus, isFalse);
      expect(picks[1].marks, isNull);
      expect(picks[1].bonus, isTrue);
    });

    testWidgets('up and down reorder the chosen questions', (tester) async {
      final exams = await pumpPicker(tester);
      await tester.tap(find.byKey(Key('pick:${_q[0]}')));
      await tester.pump();
      await tester.tap(find.byKey(Key('pick:${_q[1]}')));
      await tester.pump();
      await tester.tap(find.byKey(Key('up:${_q[1]}')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('saveQuestions')));
      await tester.pumpAndSettle();
      expect(
        [for (final p in exams.setQuestionsCalls.single.$2) p.bankQuestionId],
        [_q[1], _q[0]],
      );
    });

    testWidgets('a bad marks value is refused with a message', (tester) async {
      final exams = await pumpPicker(tester);
      await tester.tap(find.byKey(Key('pick:${_q[0]}')));
      await tester.pump();
      for (final bad in ['0', 'abc', '10000', '1.234']) {
        await tester.enterText(field('marks:${_q[0]}'), bad);
        await tester.tap(find.byKey(const Key('saveQuestions')));
        await tester.pumpAndSettle();
        expect(
          find.text('الدرجة رقم أكبر من صفر لحد 9999.99'),
          findsOneWidget,
          reason: bad,
        );
      }
      expect(exams.setQuestionsCalls, isEmpty);
    });

    testWidgets('an empty set can be saved (clears the questions)', (
      tester,
    ) async {
      final exams = await pumpPicker(
        tester,
        picks: [ExamQuestionPick(_q[0])],
        questionCount: 1,
      );
      await tester.tap(find.byKey(Key('pick:${_q[0]}')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('saveQuestions')));
      await tester.pumpAndSettle();
      expect(exams.setQuestionsCalls.single.$2, isEmpty);
    });

    testWidgets('the saved picks of this device are preselected', (
      tester,
    ) async {
      await pumpPicker(
        tester,
        picks: [
          ExamQuestionPick(_q[1], marks: const Marks(300)),
          ExamQuestionPick(_q[0], bonus: true),
        ],
        questionCount: 2,
      );
      expect(
        tester.widget<Checkbox>(find.byKey(Key('pick:${_q[1]}'))).value,
        isTrue,
      );
      expect(field('marks:${_q[1]}'), findsOneWidget);
      expect(
        tester.widget<TextField>(field('marks:${_q[1]}')).controller!.text,
        '3',
      );
      expect(find.byKey(const Key('unknownPicks')), findsNothing);
    });

    testWidgets('an exam with questions unknown on this device says so', (
      tester,
    ) async {
      await pumpPicker(tester, picks: null, questionCount: 5);
      expect(find.byKey(const Key('unknownPicks')), findsOneWidget);
    });

    testWidgets('random pick adds N of the unpicked questions', (tester) async {
      final exams = await pumpPicker(tester, random: Random(1));
      await tester.enterText(field('randomCount'), '2');
      await tester.tap(find.byKey(const Key('randomPick')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('saveQuestions')));
      await tester.pumpAndSettle();
      final ids = [
        for (final p in exams.setQuestionsCalls.single.$2) p.bankQuestionId,
      ];
      expect(ids, hasLength(2));
      expect(ids.toSet(), hasLength(2));
      expect(ids.every(_q.contains), isTrue);
    });

    testWidgets('the type filter narrows the list', (tester) async {
      await pumpPicker(tester);
      await tester.tap(find.byKey(const Key('type:essay')));
      await tester.pump();
      expect(find.byKey(Key('pick:${_q[2]}')), findsOneWidget);
      expect(find.byKey(Key('pick:${_q[0]}')), findsNothing);
    });
  });

  group('lock and gate', () {
    testWidgets('a running exam cannot change its questions', (tester) async {
      final exams = await pumpPicker(tester, status: 'running');
      expect(find.byKey(const Key('saveQuestions')), findsNothing);
      expect(find.byKey(const Key('questionsLocked')), findsOneWidget);
      expect(exams.setQuestionsCalls, isEmpty);
    });

    testWidgets('a ready exam can', (tester) async {
      await pumpPicker(tester, status: 'ready');
      expect(find.byKey(const Key('saveQuestions')), findsOneWidget);
    });

    testWidgets('a cashier (no create_exams) cannot reach the picker', (
      tester,
    ) async {
      await pumpPicker(tester, role: 'cashier', perms: const ['view_students']);
      expect(find.byKey(const Key('saveQuestions')), findsNothing);
      expect(find.byKey(Key('pick:${_q[0]}')), findsNothing);
    });
  });

  group('under the real router shell', () {
    testWidgets('an empty bank: the questions are written here, and come back '
        'chosen', (tester) async {
      tallScreen(tester);
      final auth = FakeAuthCubit(readyAs('owner'));
      final router = buildRouter(auth: auth);
      final exams = FakeExamsAccess(exams: [examEntry(fakeExamId)]);
      final empty = FakeQuestionBankAccess();
      await tester.pumpWidget(
        TeacherApp(
          router: router,
          auth: auth,
          sync: FakeSyncAccess()
            ..exams = exams
            ..groups = FakeGroupsAccess()
            ..students = FakeStudentsAccess()
            ..questionBank = empty
            ..profile = FakeProfileAccess(profileJson()),
          staff: FakeStaffAccess(),
        ),
      );
      await tester.pumpAndSettle();
      router.go(examRoute(fakeExamId));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('firstQuestions')));
      await tester.pumpAndSettle();
      // Nothing to choose from and nothing to save yet.
      expect(find.byKey(const Key('saveQuestions')), findsNothing);
      await tester.tap(find.byKey(const Key('writeQuestion')));
      await tester.pumpAndSettle();
      expect(find.byType(QuestionFormPage), findsOneWidget);
      empty.put(questionEntry(_q[0], text: 'السؤال الأول'));
      router.pop();
      await tester.pumpAndSettle();
      expect(find.byKey(Key('pick:${_q[0]}')), findsOneWidget);
      await tester.tap(find.byKey(const Key('saveQuestions')));
      await tester.pumpAndSettle();
      expect(exams.setQuestionsCalls.single.$2.single.bankQuestionId, _q[0]);
    });

    testWidgets('saving pops back to the exam page', (tester) async {
      tallScreen(tester);
      final auth = FakeAuthCubit(readyAs('owner'));
      final router = buildRouter(auth: auth);
      final exams = FakeExamsAccess(
        exams: [examEntry(fakeExamId, questionCount: 1)],
      );
      final sync = FakeSyncAccess()
        ..exams = exams
        ..groups = FakeGroupsAccess()
        ..students = FakeStudentsAccess()
        ..questionBank = bank()
        ..profile = FakeProfileAccess(profileJson());
      await tester.pumpWidget(
        TeacherApp(
          router: router,
          auth: auth,
          sync: sync,
          staff: FakeStaffAccess(),
        ),
      );
      await tester.pumpAndSettle();
      router.go(examRoute(fakeExamId));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('pickQuestions')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('pick:${_q[0]}')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('saveQuestions')));
      await tester.pumpAndSettle();
      expect(exams.setQuestionsCalls, hasLength(1));
      expect(find.byKey(const Key('saveQuestions')), findsNothing);
      expect(find.byKey(const Key('pickQuestions')), findsOneWidget);
    });
  });
}
