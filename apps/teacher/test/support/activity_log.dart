import 'package:mudarris_api/mudarris_api.dart';

import 'fake_staff.dart';

/// A few days of an account, newest first: what a teacher would look for.
List<ActivityEntry> sampleLog() {
  const mona = {'id': staffUuid1, 'name': 'منى سعيد'};
  const karim = {'id': staffUuid2, 'name': 'كريم عادل'};
  const me = {'id': 'owner', 'name': 'أحمد هادي'};
  Map<String, Object?> about(String kind, String name, [int? n]) => {
    'kind': kind,
    'id': n == null ? null : '00000000-0000-4000-8000-${'$n'.padLeft(12, '0')}',
    'name': name,
  };
  const none = {
    'discountType': 'none',
    'discountValue': '0.00',
    'discountIsPercent': true,
  };
  final entries = <Map<String, Object?>>[
    {
      'at': '2026-12-05T14:40:00.000Z',
      'action': 'payment.reopened',
      'topic': 'money',
      'actor': mona,
      'about': about('student', 'يوسف سمير', 101),
      'month': '2026-12',
      'amount': '250.00',
      'note': 'المبلغ غلط',
    },
    {
      'at': '2026-12-05T13:05:00.000Z',
      'action': 'student.terms_changed',
      'topic': 'money',
      'actor': karim,
      'about': about('student', 'مريم هادي', 102),
      'terms': {
        'before': none,
        'after': {
          'discountType': 'custom',
          'discountValue': '25.00',
          'discountIsPercent': true,
        },
      },
    },
    {
      'at': '2026-12-04T18:20:00.000Z',
      'action': 'invoice.extra_added',
      'topic': 'money',
      'actor': mona,
      'about': about('student', 'يوسف سمير', 101),
      'month': '2026-12',
      'amount': '60.00',
      'note': 'ملزمة الباب الأول',
    },
    {
      'at': '2026-12-04T17:55:00.000Z',
      'action': 'exam.status_changed',
      'topic': 'exams',
      'actor': karim,
      'about': about('exam', 'امتحان الشهر', 600),
      'from': 'running',
      'to': 'finished',
    },
    {
      'at': '2026-12-02T11:10:00.000Z',
      'action': 'student.deleted',
      'topic': 'students',
      'actor': karim,
      'about': about('student', 'عمر خالد'),
    },
    {
      'at': '2026-12-02T09:30:00.000Z',
      'action': 'group.terms_changed',
      'topic': 'money',
      'actor': me,
      'about': about('group', 'تالتة ثانوي أ', 1),
      'terms': {
        'before': {'billingMode': 'monthly', 'pricePerMonth': '250.00'},
        'after': {'billingMode': 'monthly', 'pricePerMonth': '300.00'},
      },
    },
  ];
  return [
    for (final (i, e) in entries.indexed)
      ActivityEntry.fromJson({'id': 'log-$i', ...e}),
  ];
}
