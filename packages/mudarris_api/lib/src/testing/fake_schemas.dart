import '../core/phone.dart';

/// Ports of the API's strict zod payload schemas (`apps/api/src/**/*.commands.ts`), used by
/// `FakeSyncServer` before the permission check, exactly where the API validates: an unknown
/// key, a missing required key, a wrong type or an out-of-range value is `validation_failed`
/// for every documented command, modelled or not.
///
/// Validation only (no normalisation): handlers normalise what they store. Refinements that
/// need the database (live group, known exemption reason, lesson exists) stay in the handlers.
typedef FakeCheck = void Function(Object? value, String at);

/// Thrown by a [FakeCheck]; `FakeSyncServer` turns it into `rejected validation_failed`.
class FakeSchemaError implements Exception {
  FakeSchemaError(this.message);
  final String message;
  @override
  String toString() => 'FakeSchemaError($message)';
}

Never _bad(String at, String what) => throw FakeSchemaError('$at: $what');

/// A key of an object shape.
class _Key {
  const _Key(this.check, {this.required = false});
  final FakeCheck check;
  final bool required;
}

_Key _req(FakeCheck c) => _Key(c, required: true);
_Key _opt(FakeCheck c) => _Key(c);

/// `z.object({...}).strict()`; [minKeys] models the "at least one field" refinements.
FakeCheck _obj(Map<String, _Key> keys, {int minKeys = 0}) => (v, at) {
  if (v is! Map) _bad(at, 'must be an object');
  for (final k in v.keys) {
    if (!keys.containsKey(k)) _bad(at, 'unknown key $k');
  }
  for (final e in keys.entries) {
    if (!v.containsKey(e.key)) {
      if (e.value.required) _bad(at, '${e.key} is required');
      continue;
    }
    e.value.check(v[e.key], '$at.${e.key}');
  }
  if (v.length < minKeys) _bad(at, 'needs at least $minKeys key(s)');
};

FakeCheck _nul(FakeCheck c) => (v, at) {
  if (v != null) c(v, at);
};

FakeCheck _arr(
  FakeCheck item, {
  int min = 0,
  int max = 1 << 30,
  Object? Function(Object?)? distinctBy,
}) => (v, at) {
  if (v is! List) _bad(at, 'must be an array');
  if (v.length < min || v.length > max) _bad(at, 'length $min..$max');
  for (var i = 0; i < v.length; i++) {
    item(v[i], '$at[$i]');
  }
  if (distinctBy != null && v.map(distinctBy).toSet().length != v.length) {
    _bad(at, 'must be distinct');
  }
};

FakeCheck _str({int min = 0, int max = 1 << 30, bool trim = true}) => (v, at) {
  if (v is! String) _bad(at, 'must be a string');
  final s = trim ? v.trim() : v;
  if (s.length < min || s.length > max) _bad(at, 'length $min..$max');
};

FakeCheck _re(RegExp re) => (v, at) {
  if (v is! String || !re.hasMatch(v)) _bad(at, 'must match ${re.pattern}');
};

FakeCheck _enum(Set<String> values) => (v, at) {
  if (v is! String || !values.contains(v)) _bad(at, 'must be one of $values');
};

/// `z.number().int().min().max()`: a JS number, so an integral double is accepted.
FakeCheck _int(int min, int max) => (v, at) {
  if (v is! num || v != v.truncate() || v < min || v > max) {
    _bad(at, 'must be an integer $min..$max');
  }
};

void _bool(Object? v, String at) {
  if (v is! bool) _bad(at, 'must be a boolean');
}

final _uuidRe = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);
final FakeCheck _uuid = _re(_uuidRe);

final _moneyRe = RegExp(r'^\d{1,10}(\.\d{1,2})?$');
final _signedRe = RegExp(r'^-?\d{1,10}(\.\d{1,2})?$');
final _marksRe = RegExp(r'^\d{1,4}(\.\d{1,2})?$');

int _piastres(String s) {
  final neg = s.startsWith('-');
  final parts = (neg ? s.substring(1) : s).split('.');
  final frac = (parts.length > 1 ? parts[1] : '').padRight(2, '0');
  final v = int.parse(parts[0]) * 100 + int.parse(frac);
  return neg ? -v : v;
}

final FakeCheck _money = _re(_moneyRe);

/// `zCommandAmount`: money > 0 and at most 1000000.00.
void _amount(Object? v, String at) {
  _money(v, at);
  final p = _piastres(v as String);
  if (p <= 0 || p > 100000000) _bad(at, 'must be > 0 and <= 1000000.00');
}

/// `zCommandDelta`: signed, non-zero, |delta| <= 1000000.00.
void _delta(Object? v, String at) {
  if (v is! String || !_signedRe.hasMatch(v)) {
    _bad(at, 'must be a signed money string');
  }
  final p = _piastres(v);
  if (p == 0 || p.abs() > 100000000) {
    _bad(at, 'non-zero, |delta| <= 1000000.00');
  }
}

final FakeCheck _marks = _re(_marksRe);

void _positiveMarks(Object? v, String at) {
  _marks(v, at);
  if (_piastres(v as String) <= 0) _bad(at, 'must be greater than zero');
}

final _tsRe = RegExp(
  r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,9})?(Z|[+-]\d{2}:\d{2})$',
);

void _ts(Object? v, String at) {
  if (v is! String || !_tsRe.hasMatch(v) || DateTime.tryParse(v) == null) {
    _bad(at, 'must be an ISO timestamp with seconds and offset');
  }
  final y = int.parse(v.substring(0, 4));
  if (y < 1900 || y > 2999) _bad(at, 'year 1900..2999');
}

void _date(Object? v, String at) {
  final m = v is String
      ? RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(v)
      : null;
  if (m == null) _bad(at, 'must be YYYY-MM-DD');
  final y = int.parse(m.group(1)!);
  final mo = int.parse(m.group(2)!);
  final d = int.parse(m.group(3)!);
  final t = DateTime.utc(y, mo, d);
  if (y < 1900 || y > 2999 || t.month != mo || t.day != d) {
    _bad(at, 'not a real date');
  }
}

void _month(Object? v, String at) {
  final m = v is String
      ? RegExp(r'^(\d{4})-(0[1-9]|1[0-2])$').firstMatch(v)
      : null;
  if (m == null) _bad(at, 'must be YYYY-MM');
  final y = int.parse(m.group(1)!);
  if (y < 1900 || y > 2999) _bad(at, 'year 1900..2999');
}

/// The student schema's phone: a string that canonicalises (so `""` is invalid).
void _phone(Object? v, String at) {
  if (v is! String || canonicalPhone(v) == null) {
    _bad(at, 'must be an Egyptian mobile number');
  }
}

const kFakeStages = {'primary', 'preparatory', 'secondary'};
const kFakeGrades = {
  '1st_primary',
  '2nd_primary',
  '3rd_primary',
  '4th_primary',
  '5th_primary',
  '6th_primary',
  '1st_preparatory',
  '2nd_preparatory',
  '3rd_preparatory',
  '1st_secondary',
  '2nd_secondary',
  '3rd_secondary',
};
const kFakeTerms = {'term1', 'term2'};

final FakeCheck _stage = _enum(kFakeStages);
final FakeCheck _grade = _enum(kFakeGrades);
final FakeCheck _term = _enum(kFakeTerms);

/// `groups/group.commands.ts` scheduleItem.
final FakeCheck _scheduleItem = _obj({
  'day': _req(
    _enum({
      'saturday',
      'sunday',
      'monday',
      'tuesday',
      'wednesday',
      'thursday',
      'friday',
    }),
  ),
  'time': _req(_re(RegExp(r'^([01]\d|2[0-3]):[0-5]\d$'))),
  'durationMinutes': _req(_int(15, 480)),
  'location': _opt(_str(max: 100)),
});

/// `students/student.commands.ts` fields (all optional here; create adds the required ones).
final Map<String, _Key> _studentFields = {
  'name': _opt(_str(min: 1, max: 200)),
  'phone': _opt(_nul(_phone)),
  'parentName': _opt(_nul(_str(max: 200))),
  'parentPhone': _opt(_nul(_phone)),
  'groupId': _opt(_nul(_uuid)),
  'discountType': _opt(_enum({'none', 'sibling', 'free', 'custom'})),
  'discountValue': _opt(_money),
  'discountIsPercent': _opt(_bool),
  'exemptionReason': _opt(_nul(_str(max: 100))),
  'familyId': _opt(_nul(_uuid)),
  'isPrivate': _opt(_bool),
  'customMonthlyFee': _opt(_nul(_money)),
  'privateSchedule': _opt(_nul(_arr(_scheduleItem, max: 14))),
  'notes': _opt(_nul(_str(max: 2000))),
  'joinDate': _opt(_date),
  'status': _opt(_enum({'active', 'inactive', 'suspended'})),
};

final _cardRe = RegExp(r'^[0-9A-HJKMNP-TV-Z]{8}$');

final Map<String, _Key> _groupFields = {
  'name': _opt(_str(min: 1, max: 200)),
  'subject': _opt(_str(min: 1, max: 100)),
  'stage': _opt(_stage),
  'gradeYear': _opt(_grade),
  'schedule': _opt(_arr(_scheduleItem, max: 14)),
  'maxStudents': _opt(_nul(_int(1, 10000))),
  'billingMode': _opt(_enum({'monthly', 'per_session'})),
  'pricePerMonth': _opt(_money),
  'pricePerSession': _opt(_money),
  'sessionsPerPayment': _opt(_int(1, 60)),
  'chargeAbsence': _opt(_bool),
  'isOnline': _opt(_bool),
  'color': _opt(_nul(_re(RegExp(r'^#[0-9A-F]{6}$')))),
  'sortOrder': _opt(_int(0, 100000)),
};

final Map<String, _Key> _lessonFields = {
  'subject': _opt(_str(min: 1, max: 100)),
  'stage': _opt(_stage),
  'gradeYear': _opt(_nul(_grade)),
  'term': _opt(_nul(_term)),
  'name': _opt(_str(min: 1, max: 200)),
  'sortOrder': _opt(_int(0, 100000)),
};

/// `exams/question.commands.ts` (nullable optional fields; type-coherence is the handler's).
final Map<String, _Key> _questionFields = {
  'subject': _opt(_str(min: 1, max: 100)),
  'stage': _opt(_stage),
  'gradeYear': _opt(_nul(_grade)),
  'term': _opt(_nul(_term)),
  'lessonId': _opt(_nul(_uuid)),
  'type': _opt(_enum({'mcq', 'numeric', 'essay'})),
  'text': _opt(_nul(_str(min: 1, max: 5000, trim: false))),
  'textAr': _opt(_nul(_str(min: 1, max: 5000, trim: false))),
  'imageId': _opt(_nul(_uuid)),
  'optionCount': _opt(_nul(_int(2, 6))),
  'options': _opt(_nul(_arr(_str(max: 500, trim: false), max: 6))),
  'optionsAr': _opt(_nul(_arr(_str(max: 500, trim: false), max: 6))),
  'optionsInImage': _opt(_nul(_bool)),
  'correctOptions': _opt(_nul(_arr(_int(0, 5), min: 1, max: 6))),
  'acceptedAnswers': _opt(
    _nul(_arr(_str(min: 1, max: 40, trim: false), min: 1, max: 10)),
  ),
  'explanation': _opt(_nul(_str(min: 1, max: 5000, trim: false))),
  'explanationImageId': _opt(_nul(_uuid)),
  'difficulty': _opt(_enum({'easy', 'medium', 'hard'})),
  'tags': _opt(_nul(_arr(_str(min: 1, max: 40, trim: false), max: 20))),
  'defaultMarks': _opt(_nul(_positiveMarks)),
};

Object? _self(Object? v) => v;

FakeCheck _studentList() => _arr(_uuid, max: 500, distinctBy: _self);

/// `exams/exam.commands.ts` settingFields (each optional: `.partial().strict()`).
final Map<String, _Key> _examSettings = {
  'shuffleQuestions': _opt(_bool),
  'shuffleOptions': _opt(_bool),
  'allowBack': _opt(_bool),
  'questionsPerStudent': _opt(_nul(_int(1, 300))),
  'essaysPerStudent': _opt(_nul(_int(0, 300))),
  'participantStudentIds': _opt(_studentList()),
  'bonusStudentIds': _opt(_studentList()),
  'showWrongAnswersStudentIds': _opt(_studentList()),
  'smartStudents': _opt(
    _arr(
      _obj({'studentId': _req(_uuid), 'hardCount': _opt(_nul(_int(0, 300)))}),
      max: 200,
      distinctBy: (s) => (s as Map)['studentId'],
    ),
  ),
  'essayGraders': _opt(
    _arr(
      _obj({
        'staffId': _req(_uuid),
        'questionIds': _req(_arr(_uuid, max: 300, distinctBy: _self)),
      }),
      max: 20,
      distinctBy: (s) => (s as Map)['staffId'],
    ),
  ),
};

final Map<String, _Key> _examFields = {
  'kind': _opt(_enum({'online', 'paper'})),
  'groupId': _opt(_uuid),
  'title': _opt(_str(min: 1, max: 200)),
  'subject': _opt(_str(min: 1, max: 100)),
  'term': _opt(_nul(_term)),
  'examDate': _opt(_date),
  'durationMinutes': _opt(_int(1, 600)),
};

Map<String, _Key> _required(Map<String, _Key> fields, Set<String> keys) => {
  for (final e in fields.entries)
    e.key: keys.contains(e.key) ? _req(e.value.check) : e.value,
};

FakeCheck _patch(Map<String, _Key> fields) =>
    _obj({'id': _req(_uuid), 'fields': _req(_obj(fields, minKeys: 1))});

final FakeCheck _answer = _obj({
  'questionId': _req(_uuid),
  'selectedOption': _opt(_nul(_int(0, 5))),
  'numericAnswer': _opt(_nul(_str(max: 40, trim: false))),
  'numericMarkedCorrect': _opt(_nul(_bool)),
  'textAnswer': _opt(_nul(_str(max: 5000, trim: false))),
  'photoIds': _opt(_arr(_uuid, max: 10, distinctBy: _self)),
  'answeredAt': _opt(_nul(_ts)),
});

final FakeCheck _paperAnswer = _obj({
  'questionId': _req(_uuid),
  'selectedOption': _opt(_nul(_int(0, 5))),
  'numericMarkedCorrect': _opt(_bool),
});

Object? _qid(Object? a) => a is Map ? a['questionId'] : a;

final FakeCheck _session = _obj({
  'studentId': _req(_uuid),
  'groupId': _req(_uuid),
  'date': _req(_date),
});

FakeCheck _sessionMark(Set<String> statuses) => _obj({
  'studentId': _req(_uuid),
  'groupId': _req(_uuid),
  'date': _req(_date),
  'status': _req(_enum(statuses)),
  'notes': _opt(_nul(_str(max: 1000))),
});

final Map<String, _Key> _moneyKey = {
  'studentId': _req(_uuid),
  'month': _req(_month),
};

/// `profile.patch` fields (`settings/profile.commands.ts`).
final Map<String, _Key> _profileFields = {
  'displayName': _opt(_str(min: 1, max: 200)),
  'honorific': _opt(_enum({'mister', 'ustaz', 'miss', 'ustaza'})),
  'gender': _opt(_enum({'male', 'female'})),
  'subjects': _opt(_arr(_str(min: 1, max: 60), max: 30)),
  'gradesTaught': _opt(_arr(_grade, max: 12)),
  'timezone': _opt(_str(min: 1, max: 64)),
  'currency': _opt(_enum({'EGP'})),
  'contactPhone': _opt(_nul(_phone)),
  'payWallet': _opt(_nul(_phone)),
  'payInstapay': _opt(_nul(_str(min: 3, max: 200))),
  'slogan': _opt(_nul(_str(max: 200))),
  'bio': _opt(_nul(_str(max: 2000))),
  'registrationOpen': _opt(_bool),
  'accent': _opt(
    _enum({
      'green',
      'blue',
      'cyan',
      'violet',
      'pink',
      'orange',
      'brown',
      'navy',
      'slate',
    }),
  ),
  'pageShowSchedule': _opt(_bool),
  'dailySummaryEnabled': _opt(_bool),
  'dailySummaryHour': _opt(_int(0, 23)),
  'quietHoursStart': _opt(_nul(_int(0, 23))),
  'quietHoursEnd': _opt(_nul(_int(0, 23))),
  'feeReminders': _opt(_bool),
  'billingMode': _opt(_enum({'monthly', 'per_session'})),
  'billDay': _opt(_int(1, 28)),
  'halfMonthThreshold': _opt(_int(1, 28)),
  'graceDays': _opt(_int(0, 27)),
  'siblingDiscountPercent': _opt((v, at) {
    if (v is! num || v < 0 || v > 100) _bad(at, 'must be a number 0..100');
  }),
  'exemptionReasons': _opt(
    _arr(
      _obj({
        'key': _req(_re(RegExp(r'^[a-z0-9_]{1,32}$'))),
        'label': _req(_str(min: 1, max: 100)),
      }),
      max: 50,
      distinctBy: (r) => (r as Map)['key'],
    ),
  ),
};

const _platforms = {
  'website',
  'youtube',
  'facebook',
  'tiktok',
  'instagram',
  'telegram',
  'x',
  'whatsapp',
};

/// The payload schema of every documented command (the 40 `###` sections of
/// docs/SYNC_PROTOCOL.md).
final Map<String, FakeCheck> kFakeCommandSchemas = {
  'student.create': _obj({
    ..._studentFields,
    'id': _req(_uuid),
    'cardCode': _req(_re(_cardRe)),
    'name': _req(_str(min: 1, max: 200)),
  }),
  'student.patch': _patch(_studentFields),
  'group.create': _obj({
    ..._required(_groupFields, {'name', 'subject', 'stage', 'gradeYear'}),
    'id': _req(_uuid),
  }),
  'group.patch': _patch(_groupFields),
  'lesson.create': _obj({
    ..._required(_lessonFields, {'subject', 'stage', 'name'}),
    'id': _req(_uuid),
  }),
  'lesson.patch': _patch(_lessonFields),
  'question.create': _obj({
    ..._required(_questionFields, {'subject', 'stage', 'type', 'difficulty'}),
    'id': _req(_uuid),
  }),
  'question.patch': _patch(_questionFields),
  'exam.create': _obj({
    ..._required(_examFields, {
      'kind',
      'groupId',
      'title',
      'subject',
      'examDate',
      'durationMinutes',
    }),
    'id': _req(_uuid),
    'settings': _opt(_obj(_examSettings)),
  }),
  'exam.patch': _patch({..._examFields, ..._examSettings}),
  'exam.set_questions': _obj({
    'examId': _req(_uuid),
    'questions': _req(
      _arr(
        _obj({
          'bankQuestionId': _req(_uuid),
          'marks': _opt(_positiveMarks),
          'bonus': _opt(_bool),
        }),
        max: 300,
        distinctBy: (q) => (q as Map)['bankQuestionId'],
      ),
    ),
  }),
  'exam.set_status': _obj({
    'examId': _req(_uuid),
    'status': _req(_enum({'draft', 'ready', 'running', 'paused', 'finished'})),
  }),
  'exam.regrade': (v, at) {
    _obj({
      'examId': _req(_uuid),
      'questionId': _req(_uuid),
      'action': _req(_enum({'set_key', 'cancel', 'restore'})),
      'correctOptions': _opt(_arr(_int(0, 5), min: 1, max: 6)),
      'acceptedAnswers': _opt(
        _arr(_str(min: 1, max: 40, trim: false), min: 1, max: 10),
      ),
    })(v, at);
    final m = v as Map;
    final keys =
        (m.containsKey('correctOptions') ? 1 : 0) +
        (m.containsKey('acceptedAnswers') ? 1 : 0);
    if (m['action'] == 'set_key' && keys != 1) {
      _bad(at, 'set_key needs exactly one of correctOptions, acceptedAnswers');
    }
    if (m['action'] != 'set_key' && keys != 0) {
      _bad(at, '${m['action']} takes no answer key');
    }
  },
  'exam_result.submit': _obj({
    'examId': _req(_uuid),
    'studentId': _req(_uuid),
    'attempt': _req(_int(0, 20)),
    'revision': _req(_int(0, 1000000)),
    'status': _req(_enum({'in_progress', 'submitted', 'timed_out', 'blocked'})),
    'answers': _req(_arr(_answer, max: 300, distinctBy: _qid)),
    'startedAt': _req(_ts),
    'submittedAt': _opt(_nul(_ts)),
    'timeTakenSeconds': _opt(_nul(_int(0, 86400))),
    'blockedReason': _opt(_nul(_str(max: 300, trim: false))),
    'tabSwitches': _opt(
      _arr(
        _obj({
          'ts': _req(_ts),
          'event': _req(_enum({'hidden', 'visible'})),
        }),
        max: 500,
      ),
    ),
  }),
  'exam_result.record_paper': _obj({
    'examId': _req(_uuid),
    'studentId': _req(_uuid),
    'answers': _req(_arr(_paperAnswer, max: 300, distinctBy: _qid)),
    'overrideScore': _opt(_marks),
    'model': _opt(_int(1, 26)),
  }),
  'essay.grade': _obj({
    'examId': _req(_uuid),
    'studentId': _req(_uuid),
    'questionId': _req(_uuid),
    'marks': _req(_marks),
    'feedback': _opt(_nul(_str(max: 1000, trim: false))),
  }),
  'exam_result.approve': _obj({
    'examId': _req(_uuid),
    'studentIds': _req(_arr(_uuid, min: 1, max: 200, distinctBy: _self)),
  }),
  'exam_result.set_bonus': _obj({
    'examId': _req(_uuid),
    'studentId': _req(_uuid),
    'bonus': _req(_marks),
  }),
  'profile.patch': _obj({'fields': _req(_obj(_profileFields, minKeys: 1))}),
  'teacher_link.set': _obj({
    'platform': _req(_enum(_platforms)),
    'url': _req(_str(min: 1, max: 500)),
    'sortOrder': _opt(_int(0, 1000)),
  }),
  'teacher_link.delete': _obj({'platform': _req(_enum(_platforms))}),
  'attendance.mark': _sessionMark({'present', 'absent', 'late'}),
  'attendance.clear': _session,
  'homework.mark': _sessionMark({'not_submitted', 'done', 'not_done', 'late'}),
  'homework.clear': _session,
  'class.log': _obj({
    'groupId': _req(_uuid),
    'date': _req(_date),
    'topic': _opt(_nul(_str(max: 200))),
    'homework': _opt(_nul(_str(max: 1000))),
  }),
  'class.plan': _obj({
    'groupId': _req(_uuid),
    'date': _req(_date),
    'plan': _req(_nul(_enum({'cancelled', 'moved', 'extra'}))),
    'newDate': _opt(_date),
    'newTime': _opt(_re(RegExp(r'^([01]\d|2[0-3]):[0-5]\d$'))),
    'durationMinutes': _opt(_int(15, 480)),
    'note': _opt(_nul(_str(max: 300))),
  }),
  'expense.save': _obj({
    'id': _req(_uuid),
    'date': _req(_date),
    'category': _req(
      _enum({'rent', 'staff', 'printing', 'transport', 'other'}),
    ),
    'amount': _req(_amount),
    'note': _opt(_nul(_str(max: 200))),
  }),
  'expense.delete': _obj({'id': _req(_uuid)}),
  'entity.delete': _obj({
    'entity': _req(_enum({'group', 'student', 'lesson', 'question', 'exam'})),
    'id': _req(_uuid),
  }),
  'student.erase': _obj({'id': _req(_uuid)}),
  'pending_registration.dismiss': _obj({'id': _req(_uuid)}),
  'pending_registration.convert': _obj({
    'id': _req(_uuid),
    'student': _req(
      _obj({
        ..._studentFields,
        'id': _opt(_uuid),
        'cardCode': _opt(_re(_cardRe)),
        'name': _req(_str(min: 1, max: 200)),
      }),
    ),
  }),
  'payment.record': _obj({
    ..._moneyKey,
    'amount': _req(_amount),
    'method': _opt(_enum({'cash', 'instapay', 'wallet', 'other'})),
    'note': _opt(_str(max: 500)),
  }),
  'payment.reopen': _obj({
    ..._moneyKey,
    'seenCollected': _req(_money),
    'seenEventIds': _req(_arr(_uuid, max: 200)),
    'reason': _opt(_str(max: 500)),
  }),
  'invoice.create': _obj(_moneyKey),
  'invoice.cancel': _obj({..._moneyKey, 'reason': _opt(_str(max: 200))}),
  'invoice.uncancel': _obj(_moneyKey),
  'invoice.adjust': _obj({
    ..._moneyKey,
    'delta': _req(_delta),
    'reason': _req(_str(min: 1, max: 200)),
  }),
  'invoice.add_extra': _obj({
    ..._moneyKey,
    'title': _req(_str(min: 1, max: 60)),
    'amount': _req(_amount),
  }),
  'invoice.remove_extra': _obj({'id': _req(_uuid)}),
  'invoice_adjustment.confirm': _obj({'id': _req(_uuid)}),
  'invoice_adjustment.dismiss': _obj({'id': _req(_uuid)}),
  'credit.apply': _obj({..._moneyKey, 'amount': _req(_amount)}),
  'credit.refund': _obj({
    'studentId': _req(_uuid),
    'amount': _req(_amount),
    'note': _opt(_str(max: 500)),
  }),
  'money_conflict.resolve': _obj({
    'id': _req(_uuid),
    'action': _req(_enum({'acknowledge', 'restore_payment'})),
  }),
  'billing_calendar.set': _obj({
    'month': _req(_month),
    'percent': _req(_int(0, 100)),
  }),
};
