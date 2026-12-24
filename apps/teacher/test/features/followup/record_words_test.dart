import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/repos/follow_up_repository.dart';
import 'package:mudarris_teacher/features/followup/record_words.dart';
import 'package:mudarris_teacher/features/whatsapp/template_vars.dart';
import 'package:mudarris_teacher/features/whatsapp/templates_repository.dart';

import '../../support/fake_students.dart';

void main() {
  final student = StudentRow.fromJson(studentJson('s1', name: 'أحمد علي'));

  test('attendance and homework in a few words', () {
    String att(int all, int absent, int late) => attendanceWordsAr(
      MonthRecord(classes: all, absent: absent, late: late),
    );
    expect(att(0, 0, 0), '');
    expect(att(8, 0, 0), 'كل الحصص (8)');
    expect(att(8, 1, 2), '7 من 8 حصص، وتأخير مرتين');
    expect(att(4, 0, 1), 'كل الحصص (4)، وتأخير مرة');
    String hw(int all, int missed) =>
        homeworkWordsAr(MonthRecord(homework: all, homeworkMissed: missed));
    expect(hw(0, 0), '');
    expect(hw(6, 0), 'اتعمل كله (6)');
    expect(hw(6, 2), '4 من 6');
  });

  test('a line for each exam', () {
    expect(
      examsWordsAr(
        MonthRecord(
          exams: [
            ExamMark(
              title: 'كهربية',
              date: '2026-12-10',
              percent: 91.67,
              score: Marks.parse('27.50'),
              of: Marks.parse('30.00'),
            ),
          ],
        ),
      ),
      'كهربية: 27.5 من 30 (92%)',
    );
  });

  test('why, as the teacher reads it and as the family does', () {
    final f = FollowUp(
      student,
      absentInRow: 2,
      homework: (missed: 3, of: 4),
      marks: (now: 60, before: 85),
      money: (months: 2, left: Money.parse('500.00')),
    );
    expect(
      [for (final c in f.concerns) concernAr(f, c)],
      [
        'غياب آخر حصتين',
        'نزول من 85% لـ60%',
        'الواجب ناقص 3 مرات من آخر 4',
        'متأخر شهرين: 500 ج.م',
      ],
    );
    final family = concernsForFamilyAr(f);
    expect(family.split('\n'), hasLength(3));
    // What is owed is never put beside the child's level.
    expect(family, isNot(contains('500')));
  });

  test(
    'the month report reads whole, and drops what the month does not have',
    () {
      final values = {
        kVarStudent: 'أحمد علي',
        kVarMonth: 'ديسمبر 2026',
        kVarAttendance: '7 من 8 حصص',
        kVarHomework: '',
        kVarExams: 'كهربية: 27.5 من 30 (92%)',
        kVarRemaining: '',
        kVarTeacher: 'مستر سامي',
      };
      expect(
        renderTemplate(
          kDefaultTemplates[TemplateKind.monthReport]!.body,
          values,
        ),
        'أهلًا بحضرتك،\n'
        'تقرير أحمد علي عن ديسمبر 2026\n'
        'الحضور: 7 من 8 حصص\n'
        'الامتحانات:\nكهربية: 27.5 من 30 (92%)\n'
        'مستر سامي',
      );
    },
  );

  test('the default texts are right for a son and a daughter', () {
    for (final e in kDefaultTemplates.entries) {
      expect(e.value.body, startsWith('أهلًا بحضرتك،'), reason: '${e.key}');
      expect(e.value.body, isNot(contains('الطالب/ـة')), reason: '${e.key}');
      // Read with every fact in it, nothing is left as a variable.
      final read = renderTemplate(e.value.body, kSampleValues);
      expect(read, contains('أحمد علي'), reason: '${e.key}');
      expect(read, isNot(contains('{')), reason: '${e.key}');
    }
  });

  test(
    'every default text uses only variables that can have a value in it',
    () {
      for (final e in kDefaultTemplates.entries) {
        final used = RegExp(
          r'\{[^{}\s][^{}]*\}',
        ).allMatches(e.value.body).map((m) => m.group(0)!);
        expect(variablesOf(e.key), containsAll(used), reason: '${e.key}');
      }
    },
  );
}
