import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/features/exam_paper/exam_paper_kit.dart';
import 'package:mudarris_teacher/features/exam_paper/print_exam_page.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_exams.dart';
import '../../support/fake_paper.dart';
import '../../support/fake_results.dart';
import '../../support/pump_app.dart';

/// How many pages a PDF has.
int pagesOf(Uint8List pdf) => RegExp(
  r'/Type\s*/Page\b',
).allMatches(latin1.decode(pdf, allowInvalid: true)).length;

void main() {
  late List<(Uint8List, String)> printed;
  late List<(Uint8List, String)> shared;

  setUp(() {
    printed = [];
    shared = [];
  });

  Future<void> pump(
    WidgetTester tester,
    ExamPaperKit kit, {
    String role = 'owner',
    List<String> perms = const [],
    Object? error,
  }) async {
    tallScreen(tester);
    await tester.pumpWidget(
      wrapApp(
        FakeAuthCubit(readyAs(role, perms)),
        PrintExamPage(
          examId: fakeExamId,
          load: () async => error == null ? kit : throw error,
          files: FakeExamFilesAccess(questionsFile: kit.file),
          print: (pdf, name) async {
            printed.add((pdf, name));
            return true;
          },
          share: (pdf, name) async {
            shared.add((pdf, name));
            return true;
          },
        ),
      ),
    );
    await tester.pump();
  }

  /// The texts are drawn by the engine, which takes real time.
  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 400 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 1));
    }
    expect(done(), isTrue);
    await tester.pump();
  }

  Future<void> tapAndWait(
    WidgetTester tester,
    String key,
    List<Object> out,
  ) async {
    final from = out.length;
    await tester.tap(find.byKey(Key(key)));
    await until(tester, () => out.length > from);
  }

  String textOf(WidgetTester tester, String key) =>
      tester.widget<Text>(find.byKey(Key(key))).data!;

  testWidgets('one paper for all: print one, photocopy it for the class', (
    tester,
  ) async {
    await pump(tester, paperKit());
    expect(find.text('10 أسئلة، 3 طلاب'), findsOneWidget);
    await until(
      tester,
      () => textOf(tester, 'printText:papers').contains('صفحة'),
    );
    expect(
      textOf(tester, 'printText:papers'),
      'النسخة صفحة واحدة. اطبع واحدة وصوّرها 3 مرات.',
    );
    expect(find.byKey(const Key('models:2')), findsNothing);
    await tapAndWait(tester, 'print:papers', printed);
    expect(pagesOf(printed.single.$1), 1);
    expect(printed.single.$2, 'امتحان امتحان الشهر');
    // Named answer sheets, two on a page: two pages for three students.
    await tapAndWait(tester, 'print:sheets', printed);
    expect(pagesOf(printed.last.$1), 2);
    await tester.tap(find.byKey(const Key('named')));
    await tester.pump();
    await tapAndWait(tester, 'share:sheets', shared);
    expect(pagesOf(shared.single.$1), 1);
    await tapAndWait(tester, 'print:key', printed);
    expect(pagesOf(printed.last.$1), 1);
  });

  testWidgets('models: how many of each to photocopy follows the choice', (
    tester,
  ) async {
    await pump(tester, paperKit(shuffle: true));
    expect(find.byKey(const Key('plan:same')), findsNothing);
    expect(textOf(tester, 'printText:papers'), contains('من كل نموذج نسختين'));
    await tester.tap(find.byKey(const Key('models:3')));
    await tester.pump();
    expect(
      textOf(tester, 'printText:papers'),
      contains('من كل نموذج نسخة واحدة'),
    );
    await tapAndWait(tester, 'print:papers', printed);
    expect(pagesOf(printed.single.$1), greaterThanOrEqualTo(3));
  });

  testWidgets('a paper with each name has no key and no choice about names', (
    tester,
  ) async {
    await pump(tester, paperKit());
    await tester.tap(find.byKey(const Key('plan:each')));
    await tester.pump();
    expect(find.byKey(const Key('named')), findsNothing);
    expect(find.byKey(const Key('print:key')), findsNothing);
    await tapAndWait(tester, 'print:papers', printed);
    expect(pagesOf(printed.single.$1), greaterThanOrEqualTo(3));
  });

  testWidgets('a group without students: no names, still a paper to copy', (
    tester,
  ) async {
    await pump(tester, paperKit(students: const []));
    expect(find.byKey(const Key('named')), findsNothing);
    await tapAndWait(tester, 'print:sheets', printed);
    expect(pagesOf(printed.single.$1), 1);
    await tester.tap(find.byKey(const Key('plan:each')));
    await tester.pump();
    expect(find.byKey(const Key('print:papers')), findsNothing);
    expect(find.textContaining('مفيش طلاب في المجموعة'), findsOneWidget);
  });

  testWidgets('an exam of essays has no answer sheet, and says why', (
    tester,
  ) async {
    await pump(tester, paperKit(mcq: 0, essays: 3));
    expect(find.byKey(const Key('print:papers')), findsOneWidget);
    expect(find.byKey(const Key('print:sheets')), findsNothing);
    expect(find.textContaining('مفيش أسئلة اختياري'), findsOneWidget);
  });

  testWidgets('without run_exams nothing is loaded: the answers are on it', (
    tester,
  ) async {
    await pump(
      tester,
      paperKit(),
      role: 'assistant',
      perms: const ['view_exams', 'grade_exams'],
    );
    expect(find.byKey(const Key('print:papers')), findsNothing);
  });

  testWidgets('questions that cannot be read: says so and tries again', (
    tester,
  ) async {
    await pump(tester, paperKit(), error: Exception('x'));
    expect(find.byKey(const Key('paperKitRetry')), findsOneWidget);
  });
}
