import 'package:mudarris_api/mudarris_api.dart';

Map<String, Object?> teacherJson({String? accent, String? slogan}) => {
  'tenantId': 'tA',
  'slug': 'sami',
  'displayName': 'أ. سامي',
  'honorific': 'ustaz',
  'gender': 'male',
  'subjects': ['math'],
  'gradesTaught': ['1st_secondary'],
  'slogan': slogan ?? 'نتعلم بشغف',
  'bio': null,
  'contactPhone': null,
  'links': <Object?>[],
  'branding': {'logoUrl': null, 'accentColor': accent},
  'timezone': 'Africa/Cairo',
};

/// One change of a class, as `/family/home` has it.
Map<String, Object?> changeJson(
  String date,
  String plan, {
  String? newDate,
  String? newTime,
  int? minutes,
  String? note,
}) => {
  'date': date,
  'plan': plan,
  'newDate': newDate,
  'newTime': newTime,
  'durationMinutes': minutes,
  'note': note,
};

/// What is written about a class: `lastClass`, or a day of `/family/classes`.
Map<String, Object?> classJson(
  String date, {
  String? topic,
  String? homework,
  Map<String, Object?>? change,
}) => {'date': date, 'topic': topic, 'homework': homework, 'change': ?change};

Map<String, Object?> _base(
  String scope, {
  String today = '2026-12-10',
  List<Map<String, Object?>> changes = const [],
  Map<String, Object?>? lastClass,
}) => {
  'today': today,
  'month': today.substring(0, 7),
  'scope': scope,
  'teacher': teacherJson(),
  'student': {
    'id': 'st1',
    'name': 'عمر أحمد',
    'status': 'active',
    'joinDate': '2025-01-01',
    'group': {
      'id': 'g1',
      'name': 'أولى ثانوي - سبت',
      'subject': 'رياضيات',
      'stage': 'secondary',
      'gradeYear': '1st_secondary',
      'isOnline': false,
      'schedule': [
        {
          'day': 'saturday',
          'time': '16:00',
          'durationMinutes': 90,
          'location': 'سنتر النور',
        },
        {
          'day': 'tuesday',
          'time': '18:30',
          'durationMinutes': 60,
          'location': null,
        },
      ],
    },
    'privateSchedule': null,
  },
  'attendance': {
    'counts': {'present': 5, 'absent': 1, 'late': 2},
    'lastDays': [
      {'date': '2026-12-08', 'status': 'present'},
      {'date': '2026-12-05', 'status': 'late'},
      {'date': '2026-12-01', 'status': 'absent'},
    ],
  },
  'homework': {
    'counts': {'done': 4, 'not_done': 1, 'late': 1, 'not_submitted': 2},
    'lastDays': [
      {'date': '2026-12-09', 'status': 'done'},
      {'date': '2026-12-02', 'status': 'not_submitted'},
    ],
  },
  'latestExam': {
    'examId': '11111111-1111-4111-8111-111111111111',
    'title': 'اختبار الجبر',
    'subject': 'math',
    'examDate': '2026-12-01',
    'status': 'graded',
    'score': '17.00',
    'totalMarks': '20.00',
    'percent': 85,
    'submittedAt': '2026-12-01T10:30:00.000Z',
  },
  'classChanges': changes,
  'lastClass': lastClass,
};

Map<String, Object?> parentHomeJson({
  String today = '2026-12-10',
  String invoiceStatus = 'partial',
  bool noInvoice = false,
  bool noPayment = false,
  bool noExam = false,
  String credit = '50.00',
  List<Map<String, Object?>> changes = const [],
  Map<String, Object?>? lastClass,
}) => {
  ..._base('parent', today: today, changes: changes, lastClass: lastClass),
  if (noExam) 'latestExam': null,
  'money': {
    'currentInvoice': noInvoice
        ? null
        : {
            'id': 'inv1',
            'month': '2026-12',
            'status': invoiceStatus,
            'mode': 'monthly',
            'sessionCount': null,
            'gross': '300.00',
            'discount': '0.00',
            'adjustmentsTotal': '0.00',
            'net': '300.00',
            'paid': '100.00',
            'remaining': '777.77',
            'dueOn': '2026-12-31',
            'payBy': '2027-01-05',
            'cancelReason': null,
          },
    'outstandingTotal': '888.88',
    'creditBalance': credit,
    'lastPayment': noPayment
        ? null
        : {
            'id': 'pay1',
            'kind': 'payment',
            'month': '2026-12',
            'amount': '100.00',
            'method': 'instapay',
            'paidOn': '2026-12-01',
          },
  },
};

Map<String, Object?> studentHomeJson({
  String state = 'due',
  String? month = '2026-12',
  String today = '2026-12-10',
  List<Map<String, Object?>> changes = const [],
  Map<String, Object?>? lastClass,
}) => {
  ..._base('student', today: today, changes: changes, lastClass: lastClass),
  'subscription': {'state': state, 'month': state == 'none' ? null : month},
};

ParentHome parentHome({String today = '2026-12-10', bool noInvoice = false}) =>
    ParentHome.fromJson(parentHomeJson(today: today, noInvoice: noInvoice));

StudentHome studentHome({String state = 'due'}) =>
    StudentHome.fromJson(studentHomeJson(state: state));
