import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_teacher/app/app.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/features/question_bank/lessons_page.dart';
import 'package:mudarris_teacher/features/question_bank/question_bank_page.dart';
import 'package:mudarris_teacher/features/question_bank/question_bank_routes.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_question_bank.dart';
import '../../support/fake_sync.dart';
import '../../support/pump_app.dart';

Widget app(
  Widget page, {
  String role = 'owner',
  List<String> perms = const [],
}) => wrapApp(FakeAuthCubit(readyAs(role, perms)), page);

Finder field(String key) =>
    find.descendant(of: find.byKey(Key(key)), matching: find.byType(TextField));

void main() {
  group('routes', () {
    const uuid = '00000000-0000-4000-8000-0000000000a1';
    final pages = [
      kQuestionBankRoute,
      kBankQuestionsRoute,
      kNewBankQuestionRoute,
      bankQuestionRoute(uuid),
      bankLessonRoute(uuid),
      newLessonQuestionRoute(uuid),
    ];

    test('every bank page needs create_exams, matched by section prefix', () {
      for (final p in pages) {
        expect(questionBankNestedPermission(p), 'create_exams', reason: p);
      }
      for (final p in [
        '$kQuestionBankRoute/zzz',
        '$kQuestionBankRoute/questions/nope',
        '$kQuestionBankRoute/lessons/nope',
        '/more/exams',
      ]) {
        expect(questionBankNestedPermission(p), isNull, reason: p);
      }
    });

    test(
      'create_exams alone reaches every page (the longest entry owns it)',
      () {
        final state = readyAs('assistant', ['create_exams']);
        for (final p in pages) {
          expect(authRedirect(state, p), isNull, reason: p);
        }
      },
    );

    test('view_exams alone is sent back to /more, nested pages too', () {
      final state = readyAs('assistant', ['view_exams']);
      for (final p in pages) {
        expect(authRedirect(state, p), '/more', reason: p);
      }
      expect(authRedirect(state, '/more/exams'), isNull);
    });

    test('an unknown page nested in the bank goes to the bank page', () {
      final state = readyAs('assistant', ['create_exams']);
      expect(
        authRedirect(state, '$kQuestionBankRoute/zzz'),
        kQuestionBankRoute,
      );
      expect(
        authRedirect(state, '$kQuestionBankRoute/lessons/not-a-uuid'),
        kQuestionBankRoute,
      );
    });

    test('the owner reaches them all', () {
      for (final p in pages) {
        expect(authRedirect(readyAs('owner'), p), isNull, reason: p);
      }
    });
  });

  group('lessons page', () {
    testWidgets('lists lessons with the pending pill; fails closed', (
      tester,
    ) async {
      tallScreen(tester);
      final bank = FakeQuestionBankAccess(
        lessons: [lessonEntry(fakeLessonA, name: 'الباب الأول', pending: true)],
      );
      await tester.pumpWidget(app(LessonsPage(bank: bank)));
      await tester.pumpAndSettle();
      expect(find.text('الباب الأول'), findsOneWidget);
      expect(find.text('قيد المزامنة'), findsOneWidget);
      expect(find.byKey(const Key('addLesson')), findsOneWidget);

      await tester.pumpWidget(
        app(
          LessonsPage(bank: bank),
          role: 'assistant',
          perms: const ['view_exams'],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('الباب الأول'), findsNothing);
      expect(find.byKey(const Key('addLesson')), findsNothing);
    });

    testWidgets('an empty bank explains itself', (tester) async {
      await tester.pumpWidget(app(LessonsPage(bank: FakeQuestionBankAccess())));
      await tester.pumpAndSettle();
      expect(find.text('لا توجد دروس بعد'), findsOneWidget);
    });
  });

  group('questions page', () {
    testWidgets('filters by type and by search text', (tester) async {
      tallScreen(tester);
      final bank = FakeQuestionBankAccess(
        questions: [
          questionEntry(fakeQuestionId, text: 'ما ناتج الجمع؟', pending: true),
          questionEntry(
            '00000000-0000-4000-8000-0000000000b2',
            type: 'numeric',
            text: 'احسب المساحة',
          ),
          questionEntry(
            '00000000-0000-4000-8000-0000000000b3',
            type: 'essay',
            text: 'اشرح القانون',
          ),
        ],
      );
      await tester.pumpWidget(app(QuestionBankPage(bank: bank)));
      await tester.pumpAndSettle();
      expect(find.text('ما ناتج الجمع؟'), findsOneWidget);
      expect(find.text('قيد المزامنة'), findsOneWidget);
      await tester.tap(find.byKey(const Key('filter:numeric')));
      await tester.pumpAndSettle();
      expect(find.text('احسب المساحة'), findsOneWidget);
      expect(find.text('ما ناتج الجمع؟'), findsNothing);
      await tester.tap(find.byKey(const Key('filter:all')));
      await tester.pumpAndSettle();
      await tester.enterText(field('search'), 'اشرح');
      await tester.pumpAndSettle();
      expect(find.text('اشرح القانون'), findsOneWidget);
      expect(find.text('احسب المساحة'), findsNothing);
      await tester.enterText(field('search'), 'لا شيء');
      await tester.pumpAndSettle();
      expect(find.text('لا توجد نتائج'), findsOneWidget);
    });

    testWidgets('only the lesson questions are listed, titled by the lesson', (
      tester,
    ) async {
      tallScreen(tester);
      final bank = FakeQuestionBankAccess(
        lessons: [lessonEntry(fakeLessonA, name: 'الباب الأول')],
        questions: [
          questionEntry(fakeQuestionId, lessonId: fakeLessonA, text: 'داخل'),
          questionEntry(
            '00000000-0000-4000-8000-0000000000b2',
            lessonId: fakeLessonB,
            text: 'خارج',
          ),
        ],
      );
      await tester.pumpWidget(
        app(QuestionBankPage(bank: bank, lessonId: fakeLessonA)),
      );
      await tester.pumpAndSettle();
      expect(find.text('الباب الأول'), findsOneWidget);
      expect(find.text('داخل'), findsOneWidget);
      expect(find.text('خارج'), findsNothing);
    });

    testWidgets('an image-only question is named as such', (tester) async {
      tallScreen(tester);
      final bank = FakeQuestionBankAccess(
        questions: [questionEntry(fakeQuestionId, text: null)],
      );
      await tester.pumpWidget(app(QuestionBankPage(bank: bank)));
      await tester.pumpAndSettle();
      expect(find.text('سؤال'), findsWidgets);
    });
  });

  group('under the real router shell', () {
    late FakeAuthCubit auth;
    late GoRouter router;
    late FakeQuestionBankAccess bank;

    Future<void> pump(
      WidgetTester tester,
      String location, {
      String role = 'owner',
      List<String> perms = const [],
    }) async {
      tallScreen(tester);
      auth = FakeAuthCubit(readyAs(role, perms));
      router = buildRouter(auth: auth);
      bank = FakeQuestionBankAccess(
        lessons: [lessonEntry(fakeLessonA, name: 'الباب الأول')],
        questions: [
          questionEntry(fakeQuestionId, lessonId: fakeLessonA, text: 'سؤال 1'),
        ],
      );
      final sync = FakeSyncAccess()
        ..questionBank = bank
        ..profile = FakeProfileAccess(profileJson());
      await tester.pumpWidget(
        TeacherApp(router: router, auth: auth, sync: sync),
      );
      await tester.pumpAndSettle();
      router.go(location);
      await tester.pumpAndSettle();
    }

    String location() =>
        router.routerDelegate.currentConfiguration.uri.toString();

    testWidgets('add a lesson through its dialog', (tester) async {
      await pump(tester, kQuestionBankRoute);
      await tester.tap(find.byKey(const Key('addLesson')));
      await tester.pumpAndSettle();
      expect(find.text('درس جديد'), findsWidgets);
      await tester.enterText(field('lessonName'), 'الباب الثاني');
      await tester.tap(find.text('ثانوي'));
      await tester.pump();
      await tester.tap(find.byKey(const Key('saveLesson')));
      await tester.pumpAndSettle();
      final d = bank.createdLessons.single;
      expect(d.name, 'الباب الثاني');
      expect(d.subject, 'math');
      expect(d.stage, 'secondary');
      expect(find.byKey(const Key('saveLesson')), findsNothing);
      expect(location(), kQuestionBankRoute);
    });

    testWidgets('an incomplete lesson dialog stays open with messages', (
      tester,
    ) async {
      await pump(tester, kQuestionBankRoute);
      await tester.tap(find.byKey(const Key('addLesson')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('saveLesson')));
      await tester.pumpAndSettle();
      expect(find.text('اكتب اسم الدرس'), findsOneWidget);
      expect(find.text('اختر المرحلة'), findsOneWidget);
      expect(bank.createdLessons, isEmpty);
      await tester.tap(find.text('إلغاء'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('saveLesson')), findsNothing);
    });

    testWidgets('edit a lesson: only changed fields are patched', (
      tester,
    ) async {
      await pump(tester, kQuestionBankRoute);
      await tester.tap(find.byKey(const Key('editLesson:$fakeLessonA')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(field('lessonName')).controller!.text,
        'الباب الأول',
      );
      await tester.enterText(field('lessonName'), 'الباب الجديد');
      await tester.tap(find.byKey(const Key('saveLesson')));
      await tester.pumpAndSettle();
      expect(bank.lessonPatches.single.$1, fakeLessonA);
      expect(bank.lessonPatches.single.$2, {'name': 'الباب الجديد'});
    });

    testWidgets('delete a lesson via the confirm dialog', (tester) async {
      await pump(tester, kQuestionBankRoute);
      await tester.tap(find.byKey(const Key('deleteLesson:$fakeLessonA')));
      await tester.pumpAndSettle();
      expect(find.text('حذف الدرس؟'), findsOneWidget);
      await tester.tap(find.byKey(const Key('confirmDelete')));
      await tester.pumpAndSettle();
      expect(bank.deletedLessons, [fakeLessonA]);
      expect(find.text('لا توجد دروس بعد'), findsOneWidget);
      expect(location(), kQuestionBankRoute);
    });

    testWidgets('cancelling the lesson delete keeps it', (tester) async {
      await pump(tester, kQuestionBankRoute);
      await tester.tap(find.byKey(const Key('deleteLesson:$fakeLessonA')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('إلغاء'));
      await tester.pumpAndSettle();
      expect(bank.deletedLessons, isEmpty);
      expect(find.text('الباب الأول'), findsOneWidget);
    });

    testWidgets('open a lesson, delete a question via the confirm dialog', (
      tester,
    ) async {
      await pump(tester, kQuestionBankRoute);
      await tester.tap(find.byKey(const Key('lesson:$fakeLessonA')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('addQuestion')), findsOneWidget);
      expect(find.text('سؤال 1'), findsOneWidget);
      await tester.tap(find.byKey(const Key('deleteQuestion:$fakeQuestionId')));
      await tester.pumpAndSettle();
      expect(find.text('حذف السؤال؟'), findsOneWidget);
      await tester.tap(find.byKey(const Key('confirmDelete')));
      await tester.pumpAndSettle();
      expect(bank.deletedQuestions, [fakeQuestionId]);
      expect(find.text('لا توجد أسئلة بعد'), findsOneWidget);
      expect(find.byKey(const Key('addQuestion')), findsOneWidget);
    });

    testWidgets('a question opens its form and deletes from there', (
      tester,
    ) async {
      await pump(tester, kBankQuestionsRoute);
      await tester.tap(find.byKey(const Key('question:$fakeQuestionId')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('deleteQuestion')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('deleteQuestion')));
      await tester.tap(find.byKey(const Key('deleteQuestion')));
      await tester.pumpAndSettle();
      expect(find.text('حذف السؤال؟'), findsOneWidget);
      await tester.tap(find.byKey(const Key('confirmDelete')));
      await tester.pumpAndSettle();
      expect(bank.deletedQuestions, [fakeQuestionId]);
      expect(find.byKey(const Key('deleteQuestion')), findsNothing);
      expect(find.text('لا توجد أسئلة بعد'), findsOneWidget);
    });

    testWidgets('add question from a lesson opens the prefilled form', (
      tester,
    ) async {
      await pump(tester, bankLessonRoute(fakeLessonA));
      await tester.tap(find.byKey(const Key('addQuestion')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('save')), findsOneWidget);
      await tester.tap(find.byKey(const Key('formMore')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(field('subject')).controller!.text,
        'math',
      );
    });

    testWidgets('a viewer without create_exams is sent back to /more', (
      tester,
    ) async {
      await pump(
        tester,
        kQuestionBankRoute,
        role: 'assistant',
        perms: const ['view_exams'],
      );
      expect(location(), '/more');
      router.go(bankLessonRoute(fakeLessonA));
      await tester.pumpAndSettle();
      expect(location(), '/more');
    });
  });
}
