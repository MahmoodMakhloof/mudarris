import 'dart:convert';
import 'dart:io';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:test/test.dart';

import '../support/doc_json.dart';

Map<String, dynamic> feedFixture(String entity) =>
    (fixture('feed/$entity.json') as Map).cast<String, dynamic>();

/// `entity -> backticked tokens of its "Key fields" cell` from the doc's "Feed entities" table.
Map<String, Set<String>> docFeedTable() {
  final text = readDoc('SYNC_PROTOCOL.md');
  final section = text.substring(
    text.indexOf('## Feed entities'),
    text.indexOf('## WebSocket'),
  );
  final rows = <String, Set<String>>{};
  for (final line in const LineSplitter().convert(section)) {
    final m = RegExp(r'^\| `([a-z_]+)` \|').firstMatch(line);
    if (m == null) continue;
    final cells = line.split('|');
    rows[m.group(1)!] = {
      for (final t in RegExp(r'`([A-Za-z_]+)`').allMatches(cells[4]))
        t.group(1)!,
    };
  }
  return rows;
}

void main() {
  final table = docFeedTable();

  test(
    'the doc table, kFeedEntities and the fixtures name the same entities',
    () {
      expect(table.keys.toSet(), kFeedEntities);
      final files = Directory('test/fixtures/feed')
          .listSync()
          .map((f) => f.uri.pathSegments.last.replaceAll('.json', ''))
          .toSet();
      expect(files, kFeedEntities);
    },
  );

  for (final entity in kFeedEntities) {
    test(
      '$entity: every fixture key is a documented key field, and it decodes',
      () {
        final data = feedFixture(entity);
        final documented = table[entity]!;
        void checkKeys(Map<String, dynamic> m) {
          for (final k in m.keys) {
            expect(
              documented,
              contains(k),
              reason: '$entity.$k is not in the doc table',
            );
          }
        }

        checkKeys(data);
        if (entity == 'teacher_profiles') {
          checkKeys((data['billing'] as Map).cast<String, dynamic>());
        }
        final row = decodeFeedRow(entity, data);
        expect(row, isNotNull);
        expect((row as FeedRow).raw, same(data));
      },
    );
  }

  test('decodeFeedRow picks the typed view per entity', () {
    final types = {
      for (final e in kFeedEntities)
        e: decodeFeedRow(e, feedFixture(e)).runtimeType,
    };
    expect(types, {
      'students': StudentRow,
      'groups': GroupRow,
      'lessons': LessonRow,
      'question_bank': QuestionRow,
      'exams': ExamRow,
      'exam_results': ExamResultRow,
      'teacher_profiles': TeacherProfileRow,
      'teacher_links': TeacherLinkRow,
      'attendance': AttendanceRow,
      'homework': HomeworkRow,
      'class_days': ClassDayRow,
      'pending_registrations': PendingRegistrationRow,
      'invoices': InvoiceRow,
      'invoice_adjustments': InvoiceAdjustmentRow,
      'billing_calendar': BillingCalendarRow,
      'payment_events': PaymentEventRow,
      'student_credits': StudentCreditRow,
      'money_conflicts': MoneyConflictRow,
      'expenses': ExpenseRow,
      'tenant_billing_summary': BillingSummary,
    });
  });

  group('typed fields', () {
    test('StudentRow', () {
      final s = StudentRow.fromJson(feedFixture('students'));
      expect(s.discountType, DiscountType.custom);
      expect(s.discountValue, const Money(5000));
      expect(s.customMonthlyFee, isNull);
      expect(s.status, StudentStatus.active);
      expect(s.privateSchedule!.first.location, 'السنتر');
      expect(s.privateSchedule!.last.location, isNull);
      expect(s.privateSchedule!.last.durationMinutes, 60);
      expect(s.deletedAt, isNull);
      expect(s.isDeleted, isFalse);
      expect(s.overLimitAt, isNull);
      expect(s.isOverLimit, isFalse);
      final flagged = StudentRow.fromJson({
        ...s.raw,
        'overLimitAt': '2026-12-03T08:00:00.000Z',
      });
      expect(flagged.isOverLimit, isTrue);
      expect(flagged.overLimitAt, '2026-12-03T08:00:00.000Z');
    });

    test('GroupRow (archived and deleted come from the feed only)', () {
      final g = GroupRow.fromJson(feedFixture('groups'));
      expect(g.stage, Stage.preparatory);
      expect(g.billingMode, BillingMode.monthly);
      expect(g.pricePerMonth, const Money(25000));
      expect((g.sessionsPerPayment, g.chargeAbsence), (8, true));
      // A row an older server sent, or one this phone kept from then: a class at a time.
      final old = GroupRow.fromJson(
        {...feedFixture('groups')}
          ..remove('sessionsPerPayment')
          ..remove('chargeAbsence'),
      );
      expect((old.sessionsPerPayment, old.chargeAbsence), (1, false));
      expect(g.schedule, hasLength(2));
      expect(g.status, GroupStatus.active);
      expect(
        GroupRow.fromJson({
          ...feedFixture('groups'),
          'status': 'archived',
        }).status,
        GroupStatus.archived,
      );
      expect(
        GroupRow.fromJson({
          ...feedFixture('groups'),
          'status': 'deleted',
        }).status,
        GroupStatus.deleted,
      );
    });

    test('LessonRow and QuestionRow', () {
      final l = LessonRow.fromJson(feedFixture('lessons'));
      expect(l.term, Term.term1);
      expect(
        LessonRow.fromJson({
          ...feedFixture('lessons'),
          'term': null,
          'gradeYear': null,
        }).term,
        isNull,
      );
      final q = QuestionRow.fromJson(feedFixture('question_bank'));
      expect(q.type, QuestionType.mcq);
      expect(q.difficulty, Difficulty.easy);
      expect(q.correctOptions, [2]);
      expect(q.options, ['2', '3', '4', '7']);
      expect(q.defaultMarks, const Marks(100));
      expect(q.tags, ['معادلات', 'تأسيس']);
    });

    test('ExamRow and its settings', () {
      final e = ExamRow.fromJson(feedFixture('exams'));
      expect(e.kind, ExamKind.online);
      expect(e.status, ExamStatus.finished);
      expect(e.marksPool, const Marks(1500));
      expect(e.marksOnly, isFalse);
      final byHand = ExamRow.fromJson({
        ...feedFixture('exams'),
        'kind': 'paper',
        'questionCount': 0,
        'paperTotal': '20.00',
      });
      expect(byHand.paperTotal, const Marks(2000));
      expect(byHand.marksOnly, isTrue);
      expect(e.smartStudents.last.hardCount, 3);
      expect(e.essayGraders.single.questionIds, hasLength(1));
      final s = e.settings;
      expect(s.examId, e.id);
      expect(s.questionsPerStudent, 10);
      expect(s.shuffleQuestions, isTrue);
      expect(s.smartStudents, hasLength(2));
    });

    test('ExamRow.status "archived_v9" is ExamStatus.unknown', () {
      final e = ExamRow.fromJson({
        ...feedFixture('exams'),
        'status': 'archived_v9',
      });
      expect(e.status, ExamStatus.unknown);
      expect(e.raw['status'], 'archived_v9');
    });

    test('ExamResultRow', () {
      final r = ExamResultRow.fromJson(feedFixture('exam_results'));
      expect(r.source, ResultSource.online);
      expect(r.status, ResultStatus.submitted);
      expect(r.essayState, EssayState.approved);
      expect(r.percentage, const Marks(10000));
      expect(r.effectiveScore, const Marks(1500));
      expect(r.answers.first.isCorrect, isTrue);
      expect(r.answers.last.awardedMarks, const Marks(450));
      expect(r.answers.last.photoIds, hasLength(1));
      expect(r.tabSwitches.first.event, 'hidden');
      expect(r.rank, 1);
    });

    test(
      'an empty result (draft try-out ignored) has null source, status and attempt',
      () {
        final r = ExamResultRow.fromJson({
          ...feedFixture('exam_results'),
          'source': null,
          'attempt': null,
          'revision': null,
          'status': null,
          'answers': <Object>[],
          'rank': null,
        });
        expect(r.status, isNull);
        expect(r.source, isNull);
        expect(r.attempt, isNull);
        expect(r.answers, isEmpty);
      },
    );

    test('TeacherProfileRow carries billing', () {
      final p = TeacherProfileRow.fromJson(feedFixture('teacher_profiles'));
      expect(p.honorific, Honorific.mister);
      expect(p.gender, Gender.male);
      expect(p.payWallet, '01012345671');
      expect(p.payInstapay, 'ahmed@instapay');
      expect(p.quietHoursEnd, 7);
      expect(p.feeReminders, isTrue);
      expect(p.billing.mode, BillingMode.monthly);
      expect(p.billing.graceDays, 5);
      expect(p.billing.siblingDiscountPercent, '12.50');
      expect(p.billing.exemptionReasons.first.key, 'orphan');
      expect(p.billing.exemptionReasons.first.label, 'يتيم');
    });

    test('TeacherProfileRow carries the look of his page', () {
      final json = feedFixture('teacher_profiles');
      final p = TeacherProfileRow.fromJson(json);
      expect(p.accent, 'blue');
      expect(p.pageShowSchedule, isTrue);
      expect(p.logoVersion, '00112233445566aa');
      expect(p.coverVersion, isNull);
      // A row that was stored before the page had a look.
      final old = TeacherProfileRow.fromJson(
        {...json}
          ..remove('accent')
          ..remove('pageShowSchedule')
          ..remove('logoVersion'),
      );
      expect(old.accent, 'green');
      expect(old.pageShowSchedule, isFalse);
      expect(old.logoVersion, isNull);
    });

    test(
      'TeacherLinkRow, AttendanceRow, HomeworkRow, PendingRegistrationRow',
      () {
        expect(
          TeacherLinkRow.fromJson(feedFixture('teacher_links')).platform,
          LinkPlatform.youtube,
        );
        expect(
          AttendanceRow.fromJson(feedFixture('attendance')).status,
          AttendanceStatus.late,
        );
        expect(
          HomeworkRow.fromJson(feedFixture('homework')).status,
          HomeworkStatus.notDone,
        );
        final p = PendingRegistrationRow.fromJson(
          feedFixture('pending_registrations'),
        );
        expect(p.phone, isNull);
        expect(p.parentPhone, '01212345678');
      },
    );

    test('ClassDayRow: the log, and the change of plan', () {
      final c = ClassDayRow.fromJson(feedFixture('class_days'));
      expect(c.topic, 'المعادلات التربيعية');
      expect(c.homework, 'صفحة 40 من 1 لـ10');
      expect(c.change!.plan, ClassPlan.moved);
      expect(c.change!.heldOn, '2026-12-27');
      expect(c.change!.newTime, '18:30');
      expect(c.change!.durationMinutes, isNull);
      final logged = ClassDayRow.fromJson({
        ...feedFixture('class_days'),
        'plan': null,
        'newDate': null,
        'newTime': null,
        'note': null,
      });
      expect(logged.change, isNull);
    });

    test('ExpenseRow', () {
      final e = ExpenseRow.fromJson(feedFixture('expenses'));
      expect(e.category, ExpenseCategory.rent);
      expect(e.amount.toWire(), '1500.00');
      expect(e.note, 'القاعة');
    });

    test('InvoiceRow money fields are Money', () {
      final i = InvoiceRow.fromJson(feedFixture('invoices'));
      expect(i.collected, isA<Money>());
      expect(i.collected, const Money(15000));
      expect(i.net, const Money(20000));
      expect(i.remaining, const Money(5000));
      expect(i.status, InvoiceStatus.partial);
      expect(i.mode, BillingMode.monthly);
      expect(i.origin, InvoiceOrigin.job);
      expect(i.cancelReason, isNull);
      expect(i.pricing!['unitPrice'], '250.00');
    });

    test(
      'InvoiceAdjustmentRow, BillingCalendarRow, StudentCreditRow (signed money)',
      () {
        final a = InvoiceAdjustmentRow.fromJson(
          feedFixture('invoice_adjustments'),
        );
        expect(a.delta, const Money(-2500));
        expect(a.kind, AdjustmentKind.rules);
        expect(a.reason, AdjustmentReason.studentChanged);
        expect(a.status, AdjustmentStatus.proposed);
        expect(
          BillingCalendarRow.fromJson(feedFixture('billing_calendar')).percent,
          50,
        );
        final c = StudentCreditRow.fromJson(feedFixture('student_credits'));
        expect(c.balance, const Money(-2000));
        expect(c.id, c.studentId);
      },
    );

    test('PaymentEventRow, including a reopen with a null amount', () {
      final p = PaymentEventRow.fromJson(feedFixture('payment_events'));
      expect(p.kind, PaymentEventKind.payment);
      expect(p.method, PaymentMethod.cash);
      expect(p.amount, const Money(15000));
      final reopen = PaymentEventRow.fromJson({
        ...feedFixture('payment_events'),
        'kind': 'reopen',
        'amount': null,
        'method': null,
        'seenCollected': '150.00',
        'seenEventIds': ['0193a1b2-0000-7000-8000-000000000d01'],
      });
      expect(reopen.amount, isNull);
      expect(reopen.method, isNull);
      expect(reopen.seenCollected, const Money(15000));
      expect(reopen.seenEventIds, hasLength(1));
      expect(
        PaymentEventRow.fromJson({
          ...feedFixture('payment_events'),
          'method': 'restore',
        }).method,
        PaymentMethod.restore,
      );
    });

    test('MoneyConflictRow', () {
      final m = MoneyConflictRow.fromJson(feedFixture('money_conflicts'));
      expect(m.kind, MoneyConflictKind.voidedPayment);
      expect(m.status, MoneyConflictStatus.resolved);
      expect(m.resolution, MoneyConflictResolution.acknowledged);
      expect(m.amount, const Money(10000));
      expect(m.eventIds, hasLength(2));
    });

    test('a new enum value never throws: every enum decodes to unknown', () {
      final bumped = {
        'students': ['discountType', 'status'],
        'groups': ['stage', 'billingMode', 'status'],
        'lessons': ['stage', 'term'],
        'question_bank': ['stage', 'term', 'type', 'difficulty'],
        'exams': ['kind', 'term', 'status'],
        'exam_results': ['source', 'status', 'essayState'],
        'teacher_profiles': ['honorific', 'gender'],
        'teacher_links': ['platform'],
        'tenant_billing_summary': ['status'],
        'attendance': ['status'],
        'homework': ['status'],
        'class_days': ['plan'],
        'expenses': ['category'],
        'invoices': ['mode', 'status', 'origin', 'cancelReason'],
        'invoice_adjustments': ['kind', 'reason', 'status'],
        'payment_events': ['kind', 'method'],
        'money_conflicts': ['kind', 'status', 'resolution'],
      };
      for (final MapEntry(key: entity, value: fields) in bumped.entries) {
        final data = {
          ...feedFixture(entity),
          for (final f in fields) f: 'zz_new_v9',
        };
        final row = decodeFeedRow(entity, data)!;
        final enums = row.enumFields;
        for (final f in fields) {
          expect(
            enums[f],
            isA<Enum>().having((e) => e.name, 'name', 'unknown'),
            reason: '$entity.$f',
          );
        }
      }
      final p = TeacherProfileRow.fromJson({
        ...feedFixture('teacher_profiles'),
        'billing': {
          ...(feedFixture('teacher_profiles')['billing'] as Map),
          'mode': 'yearly',
        },
      });
      expect(p.billing.mode, BillingMode.unknown);
    });
  });
}
