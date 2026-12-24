import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_family/app/di.dart';
import 'package:mudarris_family/core/labels.dart';
import 'package:mudarris_family/core/paper_image_loader.dart';
import 'package:mudarris_family/data/family_read_repository.dart';
import 'package:mudarris_family/data/keyring_store.dart';

import 'package:sqflite_sqlcipher/sqflite.dart' show Database;

import '../month/month_harness.dart';
import 'exam_fixtures.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

class FakeLoader implements PaperImageLoader {
  /// Calls that answer 403 before the first success, per URL.
  FakeLoader({this.forbiddenFirst = 0, this.alwaysForbidden = false});
  final int forbiddenFirst;
  final bool alwaysForbidden;
  final calls = <String>[];

  @override
  Future<Uint8List> load(String url) async {
    calls.add(url);
    final n = calls.where((c) => c == url).length;
    if (alwaysForbidden || n <= forbiddenFirst) {
      throw const PaperImageForbidden();
    }
    return _png;
  }
}

const _id = 'ex-1';
const _detailPath = '/family/exams/$_id';

Future<(MonthHarness, FakeLoader)> _open(
  WidgetTester t, {
  Map<String, Object?>? detail,
  FakeLoader? loader,
  FamilyScope scope = FamilyScope.parent,
  void Function(MonthHarness h)? before,
}) async {
  t.view.physicalSize = const Size(800, 6000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final h = await bootMonth(
    t,
    serverScope: scope,
    bodies: {
      pageKey(): examList([examItem(1)], trend: [85]),
      _detailPath: detail ?? examDetail(_id),
    },
  );
  final l = loader ?? FakeLoader();
  getIt
    ..unregister<PaperImageLoader>()
    ..registerSingleton<PaperImageLoader>(l);
  before?.call(h);
  await openTab(t, h, tabExams);
  await t.tap(find.text('امتحان 1'));
  await settleMonth(t);
  return (h, l);
}

void main() {
  setUp(() async => resetDependencies());
  tearDown(() async => resetDependencies());

  testWidgets('detail shows score, percent and a row per answer', (t) async {
    await _open(t);
    expect(find.text(examAnswersTitle), findsOneWidget);
    expect(find.text('17/20'), findsOneWidget);
    expect(find.text('85%'), findsOneWidget);
    expect(find.text(examKindMcq), findsOneWidget);
    expect(find.text(examKindNumeric), findsOneWidget);
    expect(find.text(examKindEssay), findsOneWidget);
    for (final n in ['1', '2', '3']) {
      expect(find.text(n), findsOneWidget, reason: 'the number on the paper');
    }
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    expect(find.byIcon(Icons.close_rounded), findsOneWidget);
    expect(find.text(examAwaitingGrading), findsOneWidget);
    expect(find.text('2/2'), findsOneWidget);
    expect(find.text('0/3'), findsOneWidget);
    expect(find.text('—/5'), findsOneWidget, reason: 'null marks: a dash');
  });

  testWidgets('the tally says which questions to go over again, and the '
      "teacher's note is there to read", (t) async {
    await _open(
      t,
      detail: examDetail(
        _id,
        answers: [
          examAnswer(1, correct: true, marks: '1.00'),
          examAnswer(2),
          examAnswer(3, correct: true, marks: '1.00'),
          examAnswer(4, answered: false),
          examAnswer(5, kind: 'essay', marks: '0.50', note: 'اكتب الخطوات'),
        ],
      ),
    );
    final tally = find.byKey(const Key('exam-tally'));
    Finder inTally(String s) =>
        find.descendant(of: tally, matching: find.text(s));
    expect(inTally('2 $examRightCount'), findsOneWidget);
    // Half the marks of an essay is not a wrong answer.
    expect(inTally('1 $examPartCount'), findsOneWidget);
    expect(inTally('السؤال 5'), findsOneWidget);
    expect(inTally('1 $examWrongCount'), findsOneWidget);
    expect(inTally('السؤال 2'), findsOneWidget);
    expect(inTally('1 $examBlankCount'), findsOneWidget);
    expect(inTally('السؤال 4'), findsOneWidget);
    expect(find.text(examBlank), findsOneWidget);
    expect(find.text('$examTeacherNote: اكتب الخطوات'), findsOneWidget);
  });

  testWidgets('essay_pending with a null score renders قيد التصحيح', (t) async {
    await _open(
      t,
      detail: examDetail(
        _id,
        status: 'essay_pending',
        score: null,
        total: null,
        percent: null,
        answers: const [],
      ),
    );
    expect(find.text(examPending), findsWidgets);
    expect(find.text('null'), findsNothing);
    expect(find.text(examNoAnswers), findsOneWidget);
  });

  testWidgets('graded paper photos open in an InteractiveViewer (pinch-zoom)', (
    t,
  ) async {
    final (_, loader) = await _open(
      t,
      detail: examDetail(
        _id,
        urls: ['https://s.example/a.jpg', 'https://s.example/b.jpg'],
      ),
    );
    expect(find.byType(InteractiveViewer), findsNWidgets(2));
    final v = t.widget<InteractiveViewer>(find.byType(InteractiveViewer).first);
    expect(v.maxScale, greaterThan(1));
    expect(loader.calls, [
      'https://s.example/a.jpg',
      'https://s.example/b.jpg',
    ]);
  });

  testWidgets('an image 403 refetches the detail exactly once, then retries', (
    t,
  ) async {
    final (h, loader) = await _open(
      t,
      detail: examDetail(_id, urls: ['https://s.example/a.jpg']),
      loader: FakeLoader(forbiddenFirst: 1),
    );
    expect(h.paths(_detailPath), hasLength(2), reason: 'initial + one refetch');
    expect(loader.calls, hasLength(2), reason: 'the image was retried once');
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.text(examPaperImageFailed), findsNothing);
  });

  testWidgets('a second 403 does not refetch again and offers a retry', (
    t,
  ) async {
    final (h, loader) = await _open(
      t,
      detail: examDetail(_id, urls: ['https://s.example/a.jpg']),
      loader: FakeLoader(alwaysForbidden: true),
    );
    expect(h.paths(_detailPath), hasLength(2));
    expect(loader.calls, hasLength(2));
    expect(find.text(examPaperImageFailed), findsOneWidget);
  });

  testWidgets('the refetch bypasses the 10 s skip and sends the held ETag', (
    t,
  ) async {
    final (h, _) = await _open(
      t,
      detail: examDetail(_id, urls: ['https://s.example/a.jpg']),
      loader: FakeLoader(forbiddenFirst: 1),
    );
    final reqs = h.fake.requests.where((r) => r.path == _detailPath).toList();
    expect(reqs, hasLength(2));
    expect(reqs.first.ifNoneMatch, isNull);
    expect(reqs.last.ifNoneMatch, isNotNull, reason: 'stable ETag, 304 path');
  });

  testWidgets('404 shows هذه النتيجة لم تعد متاحة and pops the page', (
    t,
  ) async {
    await _open(t, before: (h) => h.fake.force(_detailPath, 404));
    expect(find.text(examGone), findsOneWidget);
    expect(find.text('امتحان 1'), findsOneWidget, reason: 'back on the list');
    expect(find.text(examAnswersTitle), findsNothing);
  });

  testWidgets('404 with a warm cache pops, and the cached row is deleted', (
    t,
  ) async {
    final (h, _) = await _open(t);
    expect(find.text(examAnswersTitle), findsOneWidget);
    h.fake.force(_detailPath, 404);
    await t.runAsync(
      () => getIt<FamilyReadRepository>().refresh(
        h.entry.entryId,
        _detailPath,
        force: true,
      ),
    );
    await settleMonth(t);
    expect(find.text(examGone), findsOneWidget);
    expect(find.text(examAnswersTitle), findsNothing);
    expect(find.text('امتحان 1'), findsOneWidget, reason: 'back on the list');
    final rows = await t.runAsync(
      () => getIt<Database>().query(
        'http_cache',
        where: 'path = ?',
        whereArgs: [_detailPath],
      ),
    );
    expect(rows, isEmpty);
  });

  testWidgets('two photos share exactly one forced detail refetch', (t) async {
    final (h, loader) = await _open(
      t,
      detail: examDetail(
        _id,
        urls: ['https://s.example/a.jpg', 'https://s.example/b.jpg'],
      ),
      loader: FakeLoader(forbiddenFirst: 1),
    );
    expect(h.paths(_detailPath), hasLength(2), reason: 'initial + one refetch');
    expect(loader.calls, hasLength(4), reason: 'each photo tried twice');
    expect(find.byType(InteractiveViewer), findsNWidgets(2));
  });

  testWidgets('P4-403: a 403 on detail rechecks once and keeps the key', (
    t,
  ) async {
    final (h, _) = await _open(
      t,
      before: (h) => h.fake.force(_detailPath, 403),
    );
    await settleMonth(t);
    expect(h.fake.requests.where((r) => r.path == '/family/me'), hasLength(1));
    expect(
      (await t.runAsync(() => getIt<KeyringStore>().entries()))!,
      hasLength(1),
    );
  });

  testWidgets('student sees the same results and no money anywhere', (t) async {
    final (h, _) = await _open(t, scope: FamilyScope.student);
    expect(find.text('17/20'), findsOneWidget);
    expect(h.paths('/family/money'), isEmpty);
    expect(find.textContaining('ج.م'), findsNothing);
  });
}
