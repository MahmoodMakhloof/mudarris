import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/repos/question_bank_repository.dart';
import 'package:mudarris_teacher/features/question_bank/bank_image_picker.dart';
import 'package:mudarris_teacher/features/question_bank/question_form_page.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_question_bank.dart';
import '../../support/pump_app.dart';

Widget app(
  Widget page, {
  String role = 'owner',
  List<String> perms = const [],
}) => wrapApp(FakeAuthCubit(readyAs(role, perms)), page);

Finder field(String key) => find.descendant(
  of: find.byKey(Key(key)),
  matching: find.byType(TextField),
  matchRoot: true,
);

Future<void> type(WidgetTester tester, String key, String text) async {
  await tester.ensureVisible(field(key));
  await tester.enterText(field(key), text);
}

Future<void> tapKey(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.tap(find.byKey(Key(key)));
  await tester.pump();
}

Future<void> save(WidgetTester tester) async {
  await tapKey(tester, 'save');
  await tester.pumpAndSettle();
}

Future<void> fillBasics(
  WidgetTester tester,
  FakeQuestionBankAccess bank,
) async {
  await type(tester, 'text', 'ما ناتج 2+2؟');
}

Future<void> openMore(WidgetTester tester) => tapKey(tester, 'formMore');

void main() {
  late FakeQuestionBankAccess bank;
  final profile = FakeProfileAccess(profileJson(subjects: const ['physics']));

  setUp(() {
    bank = FakeQuestionBankAccess(
      lessons: [lessonEntry(fakeLessonA, name: 'الباب الأول')],
    );
  });

  Future<void> pumpForm(
    WidgetTester tester, {
    String? questionId,
    String? lessonId,
    BankImagePicker? picker,
    FakeProfileAccess? teacher,
    String role = 'owner',
    List<String> perms = const [],
  }) async {
    tallScreen(tester);
    await tester.pumpWidget(
      app(
        QuestionFormPage(
          bank: bank,
          profile: teacher ?? profile,
          questionId: questionId,
          lessonId: lessonId,
          picker: picker,
        ),
        role: role,
        perms: perms,
      ),
    );
    await tester.pumpAndSettle();
  }

  group('create', () {
    testWidgets('an MCQ with correct answers tapped 2 then 0 sends [2, 0]', (
      tester,
    ) async {
      await pumpForm(tester);
      await fillBasics(tester, bank);
      for (var i = 0; i < 4; i++) {
        await type(tester, 'option$i', 'اختيار $i');
      }
      await tapKey(tester, 'correct2');
      await tapKey(tester, 'correct0');
      await save(tester);
      final d = bank.createdQuestions.single;
      expect(d.type, 'mcq');
      expect(d.correctOptions, [2, 0]);
      expect(d.options, ['اختيار 0', 'اختيار 1', 'اختيار 2', 'اختيار 3']);
      expect(d.optionsInImage, isFalse);
      expect(d.text, 'ما ناتج 2+2؟');
      expect(d.stage, 'secondary');
      expect(d.subject, 'physics');
      expect(d.difficulty, 'medium');
    });

    testWidgets('missing answer key, blank option and no stage are refused', (
      tester,
    ) async {
      // A teacher of many stages has to say which; it is asked up front.
      await pumpForm(
        tester,
        teacher: FakeProfileAccess(
          profileJson(grades: const ['3rd_secondary', '1st_preparatory']),
        ),
      );
      await save(tester);
      expect(find.text('اختار المرحلة'), findsOneWidget);
      expect(find.text('اكتب نص السؤال أو ضيف صورة'), findsOneWidget);
      expect(bank.createdQuestions, isEmpty);

      await tester.tap(find.text('ثانوي'));
      await tester.pump();
      await fillBasics(tester, bank);
      await save(tester);
      expect(
        find.text('اكتب اختيارين على الأقل، والصح واحد منهم'),
        findsOneWidget,
      );
      for (var i = 0; i < 4; i++) {
        await type(tester, 'option$i', 'x$i');
      }
      await save(tester);
      expect(find.text('اختار الإجابة الصح'), findsOneWidget);
      expect(bank.createdQuestions, isEmpty);
    });

    testWidgets('a sum and an English answer are read from the left', (
      tester,
    ) async {
      await pumpForm(tester);
      TextDirection direction(String key) =>
          tester.widget<TextField>(field(key)).textDirection!;
      expect(direction('text'), TextDirection.rtl);
      await type(tester, 'text', '2 + 2 = ?');
      await type(tester, 'option0', 'Four');
      await type(tester, 'option1', 'أربعة');
      await tester.pump();
      expect(direction('text'), TextDirection.ltr);
      expect(direction('option0'), TextDirection.ltr);
      expect(direction('option1'), TextDirection.rtl);
    });

    testWidgets('boxes left empty are dropped, and the answer stays right', (
      tester,
    ) async {
      await pumpForm(tester);
      await fillBasics(tester, bank);
      await type(tester, 'option0', 'القاهرة');
      await type(tester, 'option3', 'أسوان');
      await tapKey(tester, 'correct3');
      await save(tester);
      final d = bank.createdQuestions.single;
      expect(d.options, ['القاهرة', 'أسوان']);
      expect(d.correctOptions, [1]);
    });

    testWidgets('options in an image: blank options are fine', (tester) async {
      await pumpForm(
        tester,
        picker: () async =>
            PickedBankImage(Uint8List.fromList([1, 2, 3]), 'image/png'),
      );
      await fillBasics(tester, bank);
      // Offered once there is an image to hold them.
      expect(find.byKey(const Key('optionsInImage')), findsNothing);
      await tapKey(tester, 'pickImage');
      await tester.pumpAndSettle();
      await tapKey(tester, 'optionsInImage');
      await tapKey(tester, 'correct1');
      await save(tester);
      final d = bank.createdQuestions.single;
      expect(d.optionsInImage, isTrue);
      expect(d.optionCount, 4);
      expect(d.correctOptions, [1]);
    });

    testWidgets('removing an option shifts the answer key', (tester) async {
      await pumpForm(tester);
      await fillBasics(tester, bank);
      for (var i = 0; i < 4; i++) {
        await type(tester, 'option$i', 'x$i');
      }
      await tapKey(tester, 'correct2');
      await tapKey(tester, 'correct0');
      await tapKey(tester, 'removeOption1');
      await save(tester);
      final d = bank.createdQuestions.single;
      expect(d.options, ['x0', 'x2', 'x3']);
      expect(d.correctOptions, [1, 0]);
    });

    testWidgets('options are limited to 2..6', (tester) async {
      await pumpForm(tester);
      await tapKey(tester, 'addOption');
      await tapKey(tester, 'addOption');
      expect(find.byKey(const Key('option5')), findsOneWidget);
      expect(find.byKey(const Key('addOption')), findsNothing);
      for (var i = 0; i < 4; i++) {
        await tapKey(tester, 'removeOption0');
      }
      expect(find.byKey(const Key('removeOption0')), findsNothing);
      expect(find.byKey(const Key('option1')), findsOneWidget);
    });

    testWidgets('numeric: accepted answers parsed, option fields gone', (
      tester,
    ) async {
      await pumpForm(tester);
      await fillBasics(tester, bank);
      await tester.tap(find.text('إجابة رقمية'));
      await tester.pump();
      expect(find.byKey(const Key('option0')), findsNothing);
      await type(tester, 'accepted', 'abc');
      await save(tester);
      expect(find.textContaining('abc'), findsWidgets);
      expect(bank.createdQuestions, isEmpty);
      await type(tester, 'accepted', '٣٫٥\n7/2، 3,5');
      await save(tester);
      final d = bank.createdQuestions.single;
      expect(d.type, 'numeric');
      expect(d.acceptedAnswers, ['٣٫٥', '7/2', '3,5']);
      expect(d.options, isNull);
      expect(d.correctOptions, isNull);
    });

    testWidgets('essay shows neither options nor answers', (tester) async {
      await pumpForm(tester);
      await fillBasics(tester, bank);
      await tester.tap(find.text('مقالي'));
      await tester.pump();
      expect(find.byKey(const Key('option0')), findsNothing);
      expect(find.byKey(const Key('accepted')), findsNothing);
      await save(tester);
      final d = bank.createdQuestions.single;
      expect(d.type, 'essay');
      expect(d.options, isNull);
      expect(d.acceptedAnswers, isNull);
    });

    testWidgets('a lesson prefills subject, stage, grade, term and lesson', (
      tester,
    ) async {
      await pumpForm(tester, lessonId: fakeLessonA);
      await type(tester, 'text', 'سؤال');
      for (var i = 0; i < 4; i++) {
        await type(tester, 'option$i', 'x$i');
      }
      await tapKey(tester, 'correct3');
      await save(tester);
      final d = bank.createdQuestions.single;
      expect(d.lessonId, fakeLessonA);
      expect(d.subject, 'math');
      expect(d.stage, 'secondary');
      expect(d.gradeYear, '3rd_secondary');
      expect(d.term, 'term1');
    });

    testWidgets('marks, tags, difficulty and explanation are sent', (
      tester,
    ) async {
      await pumpForm(tester);
      await fillBasics(tester, bank);
      await tester.tap(find.text('مقالي'));
      await tester.pump();
      await type(tester, 'marks', '٢٫٥');
      await openMore(tester);
      await type(tester, 'tags', 'جبر، مراجعة');
      await type(tester, 'explanation', 'لأن كذا');
      await tapKey(tester, 'difficulty:hard');
      await save(tester);
      final d = bank.createdQuestions.single;
      expect(d.defaultMarks, const Marks(250));
      expect(d.tags, ['جبر', 'مراجعة']);
      expect(d.explanation, 'لأن كذا');
      expect(d.difficulty, 'hard');
    });

    testWidgets('the next question keeps the lesson and starts empty', (
      tester,
    ) async {
      await pumpForm(tester, lessonId: fakeLessonA);
      for (var n = 1; n <= 2; n++) {
        await type(tester, 'text', 'سؤال $n');
        for (var i = 0; i < 4; i++) {
          await type(tester, 'option$i', 'x$n$i');
        }
        await tapKey(tester, 'correct$n');
        await tapKey(tester, 'saveAndNext');
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(field('text')).controller!.text, '');
      }
      final [a, b] = bank.createdQuestions;
      expect(a.text, 'سؤال 1');
      expect(a.correctOptions, [1]);
      expect(b.text, 'سؤال 2');
      expect(b.options, ['x20', 'x21', 'x22', 'x23']);
      expect(b.correctOptions, [2]);
      expect([a.lessonId, b.lessonId], [fakeLessonA, fakeLessonA]);
      expect(b.stage, 'secondary');
    });

    testWidgets('marks of zero are refused', (tester) async {
      await pumpForm(tester);
      await fillBasics(tester, bank);
      await tester.tap(find.text('مقالي'));
      await tester.pump();
      await type(tester, 'marks', '0');
      await save(tester);
      expect(find.text('الدرجة من 0.01 لـ 9999.99'), findsOneWidget);
      expect(bank.createdQuestions, isEmpty);
    });

    testWidgets('a picked image is uploaded and its id sent', (tester) async {
      await pumpForm(
        tester,
        picker: () async =>
            PickedBankImage(Uint8List.fromList([1, 2, 3]), 'image/png'),
      );
      await tester.tap(find.text('مقالي'));
      await tester.pump();
      await tapKey(tester, 'pickImage');
      await tester.pumpAndSettle();
      expect(bank.uploads.single.$2, 'image/png');
      await save(tester);
      final d = bank.createdQuestions.single;
      expect(d.imageId, fakeImageId);
      expect(d.text, isNull);
    });

    testWidgets('a failed upload shows a message and sends no image', (
      tester,
    ) async {
      bank.uploadError = const BankImageException('offline');
      await pumpForm(
        tester,
        picker: () async =>
            PickedBankImage(Uint8List.fromList([1]), 'image/png'),
      );
      await tester.tap(find.text('مقالي'));
      await tester.pump();
      await tapKey(tester, 'pickImage');
      await tester.pumpAndSettle();
      expect(
        find.text('الصورة ماترفعتش. اتأكد من النت وجرّب تاني.'),
        findsOneWidget,
      );
      await type(tester, 'text', 'سؤال');
      await save(tester);
      expect(bank.createdQuestions.single.imageId, isNull);
    });

    testWidgets('a save failure shows a message and keeps the form', (
      tester,
    ) async {
      bank.saveError = ArgumentError('no');
      await pumpForm(tester);
      await fillBasics(tester, bank);
      await tester.tap(find.text('مقالي'));
      await tester.pump();
      await save(tester);
      expect(find.text('متحفظش. راجع البيانات وجرّب تاني.'), findsOneWidget);
      expect(find.byKey(const Key('save')), findsOneWidget);
    });

    testWidgets('without create_exams the form is empty (fails closed)', (
      tester,
    ) async {
      await pumpForm(tester, role: 'assistant', perms: const ['view_exams']);
      expect(find.byKey(const Key('save')), findsNothing);
    });
  });

  group('edit', () {
    setUp(() {
      bank.questions = [questionEntry(fakeQuestionId, lessonId: fakeLessonA)];
    });

    testWidgets('sends only the changed fields', (tester) async {
      await pumpForm(tester, questionId: fakeQuestionId);
      expect(
        tester.widget<TextField>(field('text')).controller!.text,
        'ما ناتج 2+2؟',
      );
      await save(tester);
      expect(bank.questionPatches, isEmpty);
      await type(tester, 'text', 'نص جديد');
      await openMore(tester);
      await tapKey(tester, 'difficulty:hard');
      await save(tester);
      expect(bank.questionPatches.single.$1, fakeQuestionId);
      expect(bank.questionPatches.single.$2, {
        'text': 'نص جديد',
        'difficulty': 'hard',
      });
    });

    testWidgets('changing the answer key sends correctOptions in order', (
      tester,
    ) async {
      await pumpForm(tester, questionId: fakeQuestionId);
      await tapKey(tester, 'correct1');
      await save(tester);
      expect(bank.questionPatches.single.$2, {
        'correctOptions': [3, 1],
      });
    });

    testWidgets('changing the type clears the other type fields', (
      tester,
    ) async {
      await pumpForm(tester, questionId: fakeQuestionId);
      await tester.tap(find.text('إجابة رقمية'));
      await tester.pump();
      await type(tester, 'accepted', '4');
      await save(tester);
      expect(bank.questionPatches.single.$2, {
        'type': 'numeric',
        'acceptedAnswers': ['4'],
        'options': null,
        'optionCount': null,
        'correctOptions': null,
      });
    });

    testWidgets('an unknown question shows a message', (tester) async {
      await pumpForm(
        tester,
        questionId: '00000000-0000-4000-8000-0000000000ff',
      );
      expect(find.text('السؤال مش موجود'), findsOneWidget);
    });
  });
}
