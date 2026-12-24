import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_family/data/keyring_store.dart';
import 'package:mudarris_family/features/exams/exam_detail_page.dart';
import 'package:mudarris_family/features/notifications/notification_links.dart';

KeyEntry _entry(FamilyScope scope, {String? groupId = 'g1'}) => KeyEntry(
  entryId: 'e1',
  scope: scope,
  studentId: 's1',
  studentName: 'عمر',
  tenantId: 't1',
  tenantName: 'أ. سامي',
  groupId: groupId,
  addedAt: 0,
  pushRegistered: false,
);

FamilyNotification _n(String kind, [Map<String, Object?> data = const {}]) =>
    FamilyNotification.fromJson({
      'id': 'n1',
      'kind': kind,
      'title': 't',
      'body': 'b',
      'data': data,
      'createdAt': '2026-12-10T10:00:00.000Z',
      'seen': false,
    });

void main() {
  final parent = _entry(FamilyScope.parent);
  final student = _entry(FamilyScope.student);

  test('exam_result opens the exam detail with the key and the re-check', () {
    Future<bool> re(String _) async => false;
    final l = notificationLink(
      _n('exam_result', {'examId': 'x9'}),
      student,
      recheck: re,
    );
    expect(l.location, '/child/g1/exam/x9');
    final args = l.extra! as ExamDetailArgs;
    expect(args.entryId, 'e1');
    expect(args.recheckScope, re);
  });

  test('a homework and a changed class open the classes of that month', () {
    expect(
      notificationLink(
        _n('homework_set', {'groupId': 'g', 'date': '2026-11-28'}),
        student,
      ).location,
      '/child/g1/classes?entry=e1&month=2026-11',
    );
    expect(
      notificationLink(_n('class_change'), parent).location,
      '/child/g1/classes?entry=e1',
    );
  });

  test('exam_result without an exam id opens the child home', () {
    expect(
      notificationLink(_n('exam_result'), parent).location,
      '/child/g1?entry=e1',
    );
  });

  test('a payment and an extra open money for a parent key only', () {
    for (final kind in ['payment_recorded', 'invoice_extra', 'fees_due']) {
      expect(
        notificationLink(_n(kind, {'invoiceId': 'i'}), parent).location,
        '/child/g1/money?entry=e1',
      );
      final l = notificationLink(_n(kind), student);
      expect(l.location, isNot(contains('money')));
      expect(l.location, '/child/g1?entry=e1');
    }
  });

  test('attendance_* opens the month of data.date, else data.month', () {
    for (final k in ['attendance_present', 'attendance_absent']) {
      expect(
        notificationLink(_n(k, {'date': '2026-11-28'}), parent).location,
        '/child/g1/attendance?entry=e1&month=2026-11',
      );
    }
    expect(
      notificationLink(
        _n('attendance_absent', {'month': '2026-10'}),
        parent,
      ).location,
      '/child/g1/attendance?entry=e1&month=2026-10',
    );
    expect(
      notificationLink(_n('attendance_absent'), parent).location,
      '/child/g1/attendance?entry=e1',
    );
  });

  test('homework opens the homework month', () {
    expect(
      notificationLink(
        _n('homework', {'date': '2026-12-03'}),
        student,
      ).location,
      '/child/g1/homework?entry=e1&month=2026-12',
    );
  });

  test('P4-10: daily_summary opens the child home', () {
    expect(
      notificationLink(
        _n('daily_summary', {'date': '2026-12-03'}),
        parent,
      ).location,
      '/child/g1?entry=e1',
    );
  });

  test('P4-10: an unknown kind opens the inbox and never throws', () {
    for (final raw in ['brand_new_kind', '', 'EXAM_RESULT']) {
      final l = notificationLink(_n(raw, {'weird': 1}), parent);
      expect(l.location, '/notifications', reason: raw);
    }
    // A malformed payload is not an error either.
    expect(
      notificationLink(
        _n('attendance_absent', {'date': 'nope'}),
        parent,
      ).location,
      '/child/g1/attendance?entry=e1',
    );
  });

  test('a key with no child group falls back to the inbox', () {
    expect(
      notificationLink(
        _n('homework'),
        _entry(FamilyScope.parent, groupId: null),
      ).location,
      '/notifications',
    );
  });

  test('a month beyond the server month plus 2 is dropped', () {
    final n = _n('homework', {'month': '2027-03'});
    expect(
      notificationLink(n, parent, serverMonth: '2026-12').location,
      '/child/g1/homework?entry=e1',
    );
    expect(
      notificationLink(
        _n('homework', {'month': '2027-02'}),
        parent,
        serverMonth: '2026-12',
      ).location,
      '/child/g1/homework?entry=e1&month=2027-02',
    );
  });

  test('a month before 2020-01 or malformed is dropped', () {
    expect(
      notificationLink(_n('homework', {'month': '2019-12'}), parent).location,
      '/child/g1/homework?entry=e1',
    );
  });
}
