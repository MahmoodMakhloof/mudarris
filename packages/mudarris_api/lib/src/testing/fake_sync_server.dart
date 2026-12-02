import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../core/canonical_json.dart';
import '../core/money.dart';
import '../core/phone.dart';
import '../ids/codes.dart';
import '../ids/ids.dart';
import '../sync/command.dart';

/// An HTTP-level failure the fake answers with `{error: {code, message}}`.
class FakeHttpError implements Exception {
  FakeHttpError(this.status, this.code, [String? message])
    : message = message ?? code;

  final int status;
  final String code;
  final String message;

  @override
  String toString() => 'FakeHttpError($status $code)';
}

/// Who sends a command or pulls the feed.
class FakeActor {
  const FakeActor({
    required this.userId,
    required this.role,
    required this.perms,
  });

  final String userId;
  final String role;
  final Set<String> perms;

  bool get isOwner => role == 'owner';

  /// The owner passes every permission check (docs/SYNC_PROTOCOL.md "Permission check order").
  bool has(String perm) => isOwner || perms.contains(perm);
}

/// A command rejection inside a batch (stored under its commandId, like the API does).
class _Reject implements Exception {
  _Reject(this.code, [String? message]) : message = message ?? code;
  final String code;
  final String message;
}

class _Stored {
  _Stored(this.canon, this.result);
  final String canon;
  final Map<String, Object?> result;
}

class _Entry {
  _Entry(this.seq, this.entity, this.id, this.op, this.data);
  final int seq;
  final String entity;
  final String id;
  final String op;
  final Map<String, dynamic>? data;
}

/// What a handler returns for an `applied` result.
class _Applied {
  _Applied(this.entityId, [this.data]);
  final String? entityId;
  final Map<String, Object?>? data;
}

class _Ctx {
  _Ctx(this.commandId, this.payload, this.clientTs, this.actor);
  final String commandId;
  final Map<String, dynamic> payload;
  final DateTime clientTs;
  final FakeActor actor;
}

/// The permission each documented command needs (docs/SYNC_PROTOCOL.md `Permission:` lines).
/// `entity.delete` is checked per entity by its handler. This map is also the registry:
/// a type that is not a key is `unknown_command`.
const Map<String, String?> kFakeCommandPermissions = {
  'student.create': 'edit_students',
  'student.patch': 'edit_students',
  'group.create': 'edit_groups',
  'group.patch': 'edit_groups',
  'lesson.create': 'create_exams',
  'lesson.patch': 'create_exams',
  'question.create': 'create_exams',
  'question.patch': 'create_exams',
  'exam.create': 'create_exams',
  'exam.patch': 'create_exams',
  'exam.set_questions': 'create_exams',
  'exam.set_status': 'run_exams',
  'exam.regrade': 'create_exams',
  'exam_result.submit': 'run_exams',
  'exam_result.record_paper': 'grade_exams',
  'essay.grade': 'grade_exams',
  'exam_result.approve': 'create_exams',
  'exam_result.set_bonus': 'grade_exams',
  'profile.patch': 'manage_settings',
  'teacher_link.set': 'manage_settings',
  'teacher_link.delete': 'manage_settings',
  'attendance.mark': 'mark_attendance',
  'attendance.clear': 'mark_attendance',
  'homework.mark': 'mark_homework',
  'homework.clear': 'mark_homework',
  'entity.delete': null,
  'pending_registration.dismiss': 'edit_students',
  'pending_registration.convert': 'edit_students',
  'payment.record': 'collect_payments',
  'payment.reopen': 'edit_invoices',
  'invoice.create': 'edit_invoices',
  'invoice.cancel': 'edit_invoices',
  'invoice.uncancel': 'edit_invoices',
  'invoice.adjust': 'edit_invoices',
  'invoice_adjustment.confirm': 'edit_invoices',
  'invoice_adjustment.dismiss': 'edit_invoices',
  'credit.apply': 'edit_invoices',
  'credit.refund': 'edit_invoices',
  'money_conflict.resolve': 'edit_invoices',
  'billing_calendar.set': 'manage_settings',
};

/// The view permission of each feed entity (docs/SYNC_PROTOCOL.md "Feed entities");
/// `null` = any staff.
const Map<String, String?> kFakeFeedViewPermissions = {
  'students': 'view_students',
  'groups': 'view_groups',
  'lessons': 'view_exams',
  'question_bank': 'create_exams',
  'exams': 'view_exams',
  'exam_results': 'view_results',
  'teacher_profiles': null,
  'teacher_links': null,
  'attendance': 'view_attendance',
  'homework': 'view_homework',
  'pending_registrations': 'view_students',
  'invoices': 'view_invoices',
  'invoice_adjustments': 'view_invoices',
  'billing_calendar': 'view_invoices',
  'payment_events': 'view_payments',
  'student_credits': 'view_payments',
  'money_conflicts': 'view_payments',
};

final _uuidRe = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);
final _tsRe = RegExp(
  r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,9})?(Z|[+-]\d{2}:\d{2})$',
);
final _dateRe = RegExp(r'^\d{4}-\d{2}-\d{2}$');
final _monthRe = RegExp(r'^(\d{4})-(0[1-9]|1[0-2])$');
final _moneyRe = RegExp(r'^\d{1,10}(\.\d{1,2})?$');
final _cardRe = RegExp(r'^[0-9A-HJKMNP-TV-Z]{8}$');
final _colorRe = RegExp(r'^#[0-9A-F]{6}$');

const _stages = {'primary', 'preparatory', 'secondary'};
const _discountTypes = {'none', 'sibling', 'free', 'custom'};
const _studentStatuses = {'active', 'inactive', 'suspended'};
const _attendanceStatuses = {'present', 'absent', 'late'};
const _homeworkStatuses = {'not_submitted', 'done', 'not_done', 'late'};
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
const _methods = {'cash', 'instapay', 'wallet', 'other'};
const _examStatuses = {'draft', 'ready', 'running', 'paused', 'finished'};

/// `exam.set_status` moves (docs/SYNC_PROTOCOL.md): draft<->ready, ready->running,
/// running<->paused, running|paused->finished, finished->running; paper also ready->finished.
bool _transitionAllowed(String from, String to, String kind) =>
    switch ((from, to)) {
      ('draft', 'ready') || ('ready', 'draft') => true,
      ('ready', 'running') => true,
      ('running', 'paused') || ('paused', 'running') => true,
      ('running', 'finished') || ('paused', 'finished') => true,
      ('finished', 'running') => true,
      ('ready', 'finished') => kind == 'paper',
      _ => false,
    };

Map<String, dynamic> _copy(Map<dynamic, dynamic> data) =>
    (jsonDecode(jsonEncode(data)) as Map).cast<String, dynamic>();

String _iso(DateTime t) => t.toUtc().toIso8601String();

/// The in-memory sync engine behind `FakeApi`: command store, entity tables and the
/// compacted change feed. Pure Dart, no HTTP.
///
/// Faithful to docs/SYNC_PROTOCOL.md where the Teacher app's tests can observe it:
/// - **Idempotency** ("Command envelope" > Semantics): every `applied`/`rejected` result is
///   stored by lowercase `commandId`; the same id with the same `{type, payload}` (key order
///   ignored, via [canonicalJson]) returns the stored result with `replayed: true` and writes
///   nothing; a different `{type, payload}` is `rejected command_id_reused`. `retry` is never
///   stored.
/// - **Check order**: malformed command, unknown type, payload shape, permission, handler.
/// - **Feed** ("Change feed"): one entry per `(entity, id)` at its latest `seq` (compaction),
///   ordered by seq; `next` is the head when `hasMore` is false; `after > head` is
///   `409 cursor_ahead`; entities are filtered by view permission; `permsKey` identifies
///   role + permissions.
/// - **A write that changes nothing adds no feed entry and no seq** ("Last-arrival-wins").
/// - **Money** ("Money"): invoice state is a pure function of its event set; an event
///   counts iff `effectiveTs >= lastReopenTs`; `effectiveTs = least(clientTs, now + 5 min)`;
///   a reopen's time is raised past the newest seen event; overpayment and `voided_payment`
///   conflicts are derived.
///
/// Deliberately not modelled (recorded and `applied` with no feed effect): repricing,
/// per-session invoices, credit spending/refunds, adjustments, the billing calendar, exam
/// question sets and grading. Payload validation is the subset the app's tests rely on,
/// plus strict keys for the modelled commands.
class FakeSyncServer {
  FakeSyncServer({required this.tenantId, DateTime Function()? clock})
    : clock = clock ?? DateTime.now {
    _tables['teacher_profiles'] = {};
    _put('teacher_profiles', tenantId, _defaultProfile());
  }

  final String tenantId;
  DateTime Function() clock;

  /// Called with the new head after every batch or seed that advanced it.
  void Function(int head)? onHead;

  int _head = 0;
  final Map<String, Map<String, Map<String, dynamic>>> _tables = {};
  final Map<String, _Entry> _feed = {};
  final Map<String, _Stored> _stored = {};

  /// Every command that came back `applied` (first time, not replays), in order.
  final List<Command> recorded = [];

  /// Family access codes per student id: `{parent, student}` (12 raw chars each).
  final Map<String, Map<String, String>> accessCodes = {};

  final Map<String, String> _lessonAliases = {};
  final Map<String, List<Map<String, dynamic>>> _submissions = {};

  int? _failStatus;
  bool _failAfterApplying = false;
  int? _retryFrom;
  String? _permsKeyOverride;
  bool _cursorAheadOnce = false;

  /// The tenant head (last assigned seq).
  int get head => _head;

  // ---------------------------------------------------------------- switches

  /// The next `POST /sync/commands` answers HTTP [status] (`{error}` body). By default
  /// nothing is applied (a 5xx before the transaction); with [afterApplying] the batch
  /// is applied and stored first, so an identical resend replays (a lost answer).
  void failNextCommands(int status, {bool afterApplying = false}) {
    _failStatus = status;
    _failAfterApplying = afterApplying;
  }

  /// The next batch answers `retry` for the command at index [i] and every later one
  /// (an unexpected error mid-batch: earlier commands stay applied, nothing later is stored).
  void retryFromIndex(int i) => _retryFrom = i;

  /// Overrides the `permsKey` of every later feed page.
  void setPermsKey(String key) => _permsKeyOverride = key;

  /// The next pull with `after > 0` answers `409 cursor_ahead` (a server restored from
  /// another database), once.
  void resetServer() => _cursorAheadOnce = true;

  /// Writes [data] as the current row of [entity] (missing keys get defaults for the
  /// modelled entities) and adds a feed entry. Returns the row id.
  String seedEntity(String entity, Map<String, dynamic> data) {
    final row = _withDefaults(entity, _copy(data));
    final id = _rowId(entity, row);
    final before = _head;
    _put(entity, id, row);
    if (entity == 'students') _ensureAccessCodes(id);
    if (_head != before) onHead?.call(_head);
    return id;
  }

  // ---------------------------------------------------------------- reads

  /// The current row, or null (deleted or never written).
  Map<String, dynamic>? row(String entity, String id) {
    final r = _tables[entity]?[id.toLowerCase()];
    return r == null ? null : _copy(r);
  }

  /// Every current row of [entity].
  List<Map<String, dynamic>> rows(String entity) => [
    for (final r in (_tables[entity] ?? const {}).values) _copy(r),
  ];

  /// Stored submissions of one student's exam result, in arrival order.
  List<Map<String, dynamic>> submissions(String examId, String studentId) => [
    ...?_submissions['${examId.toLowerCase()}|${studentId.toLowerCase()}'],
  ];

  /// The stored result of [commandId], or null.
  Map<String, Object?>? storedResult(String commandId) =>
      _stored[commandId.toLowerCase()]?.result;

  // ---------------------------------------------------------------- feed

  /// `GET /sync/changes` for [actor].
  Map<String, Object?> changes({
    required int after,
    required int limit,
    required FakeActor actor,
  }) {
    if (after > 0 && _cursorAheadOnce) {
      _cursorAheadOnce = false;
      throw FakeHttpError(409, 'cursor_ahead', 'Cursor is ahead of the server');
    }
    if (after > _head) {
      throw FakeHttpError(409, 'cursor_ahead', 'Cursor is ahead of the server');
    }
    final visible =
        _feed.values
            .where((e) => e.seq > after && _canView(actor, e.entity))
            .toList()
          ..sort((a, b) => a.seq.compareTo(b.seq));
    final page = visible.take(limit).toList();
    final hasMore = visible.length > limit;
    return {
      'changes': [
        for (final e in page)
          {
            'seq': e.seq,
            'entity': e.entity,
            'id': e.id,
            'op': e.op,
            'data': e.data == null ? null : _copy(e.data!),
          },
      ],
      'next': hasMore ? page.last.seq : _head,
      'hasMore': hasMore,
      'permsKey': _permsKeyOverride ?? permsKeyFor(actor),
    };
  }

  /// 16 hex chars of sha256(role | sorted perms): opaque and stable, like the API's.
  static String permsKeyFor(FakeActor a) {
    final perms = a.perms.toList()..sort();
    return sha256
        .convert(utf8.encode('${a.role}|${perms.join(',')}'))
        .toString()
        .substring(0, 16);
  }

  bool _canView(FakeActor a, String entity) {
    if (a.isOwner) return true;
    if (!kFakeFeedViewPermissions.containsKey(entity)) return false;
    final p = kFakeFeedViewPermissions[entity];
    return p == null || a.perms.contains(p);
  }

  // ---------------------------------------------------------------- commands

  /// `POST /sync/commands`: validates the envelope (`400 validation_failed`), applies the
  /// commands in order and returns `{results, seq}`.
  Map<String, Object?> postCommands(Object? body, FakeActor actor) {
    if (body is! Map ||
        body['commands'] is! List ||
        (body['commands'] as List).isEmpty ||
        (body['commands'] as List).length > 100) {
      throw FakeHttpError(400, 'validation_failed', 'Malformed envelope');
    }
    final list = body['commands'] as List;
    for (final c in list) {
      if (c is! Map ||
          c['commandId'] is! String ||
          !_uuidRe.hasMatch(c['commandId'] as String)) {
        throw FakeHttpError(
          400,
          'validation_failed',
          'Malformed command entry',
        );
      }
    }
    final fail = _failStatus;
    final failAfter = _failAfterApplying;
    _failStatus = null;
    if (fail != null && !failAfter) {
      throw FakeHttpError(fail, fail >= 500 ? 'internal' : 'http_$fail');
    }
    final retryFrom = _retryFrom;
    _retryFrom = null;
    final before = _head;
    final results = <Map<String, Object?>>[];
    for (var i = 0; i < list.length; i++) {
      final c = (list[i] as Map).cast<String, dynamic>();
      final id = (c['commandId'] as String).toLowerCase();
      if (retryFrom != null && i >= retryFrom) {
        results.add({'commandId': id, 'status': 'retry'});
        continue;
      }
      results.add(_one(c, id, actor));
    }
    if (_head != before) onHead?.call(_head);
    if (fail != null) {
      throw FakeHttpError(fail, fail >= 500 ? 'internal' : 'http_$fail');
    }
    return {'results': results, 'seq': _head};
  }

  Map<String, Object?> _one(
    Map<String, dynamic> c,
    String id,
    FakeActor actor,
  ) {
    final type = c['type'];
    final payload = c['payload'];
    final canon = canonicalJson({'type': type, 'payload': payload});
    final stored = _stored[id];
    if (stored != null) {
      if (stored.canon == canon) return {...stored.result, 'replayed': true};
      return _rejected(
        id,
        'command_id_reused',
        'commandId reused with another payload',
      );
    }

    Map<String, Object?> store(Map<String, Object?> result) {
      _stored[id] = _Stored(canon, result);
      return result;
    }

    final rawTs = c['clientTs'];
    if (type is! String ||
        type.isEmpty ||
        type.length > 100 ||
        !c.containsKey('payload') ||
        rawTs is! String ||
        !_tsRe.hasMatch(rawTs) ||
        DateTime.tryParse(rawTs) == null) {
      return store(_rejected(id, 'validation_failed', 'Malformed command'));
    }
    if (!kFakeCommandPermissions.containsKey(type)) {
      return store(_rejected(id, 'unknown_command', 'Unknown command $type'));
    }
    if (payload is! Map) {
      return store(
        _rejected(id, 'validation_failed', 'payload must be an object'),
      );
    }
    final perm = kFakeCommandPermissions[type];
    if (perm != null && !actor.has(perm)) {
      return store(_rejected(id, 'forbidden', 'Missing permission $perm'));
    }
    final ctx = _Ctx(
      id,
      payload.cast<String, dynamic>(),
      DateTime.parse(rawTs).toUtc(),
      actor,
    );
    try {
      final handler = _handlers[type] ?? _recordOnly;
      final a = handler(ctx);
      recorded.add(
        Command(commandId: id, type: type, payload: payload, clientTs: rawTs),
      );
      return store({
        'commandId': id,
        'status': 'applied',
        'entityId': ?a.entityId,
        'data': ?a.data,
      });
    } on _Reject catch (r) {
      return store(_rejected(id, r.code, r.message));
    }
  }

  static Map<String, Object?> _rejected(
    String id,
    String code,
    String message,
  ) => {
    'commandId': id,
    'status': 'rejected',
    'code': code,
    'message': message,
  };

  late final Map<String, _Applied Function(_Ctx)> _handlers = {
    'student.create': _studentCreate,
    'student.patch': _studentPatch,
    'group.create': _groupCreate,
    'group.patch': _groupPatch,
    'lesson.create': _lessonCreate,
    'lesson.patch': _lessonPatch,
    'question.create': _questionCreate,
    'question.patch': _questionPatch,
    'exam.create': _examCreate,
    'exam.patch': _examPatch,
    'exam.set_status': _examSetStatus,
    'exam_result.submit': _resultSubmit,
    'profile.patch': _profilePatch,
    'teacher_link.set': _linkSet,
    'teacher_link.delete': _linkDelete,
    'attendance.mark': (c) => _sessionMark(c, SessionKind.attendance),
    'attendance.clear': (c) => _sessionClear(c, SessionKind.attendance),
    'homework.mark': (c) => _sessionMark(c, SessionKind.homework),
    'homework.clear': (c) => _sessionClear(c, SessionKind.homework),
    'entity.delete': _entityDelete,
    'pending_registration.dismiss': _registrationDismiss,
    'pending_registration.convert': _registrationConvert,
    'payment.record': _paymentRecord,
    'payment.reopen': _paymentReopen,
    'invoice.create': _invoiceCreate,
    'invoice.cancel': _invoiceCancel,
    'invoice.uncancel': _invoiceUncancel,
    'money_conflict.resolve': _conflictResolve,
  };

  /// Documented but not modelled: applied, no feed effect, entity id best effort.
  _Applied _recordOnly(_Ctx c) {
    final p = c.payload;
    final student = p['studentId'];
    final month = p['month'];
    final String? entityId;
    if (p['examId'] is String) {
      entityId = (p['examId'] as String).toLowerCase();
    } else if (student is String && month is String) {
      entityId = invoiceId(student, month);
    } else if (student is String) {
      entityId = student.toLowerCase();
    } else if (p['id'] is String) {
      entityId = (p['id'] as String).toLowerCase();
    } else if (month is String) {
      entityId = calendarRowId(month);
    } else {
      entityId = null;
    }
    return _Applied(entityId);
  }

  // ---------------------------------------------------------------- store

  /// Writes a row and adds a feed entry, unless nothing but `updatedAt` changed.
  bool _put(String entity, String id, Map<String, dynamic> data) {
    final table = _tables.putIfAbsent(entity, () => {});
    final old = table[id];
    if (old != null && _sameIgnoringUpdatedAt(old, data)) return false;
    table[id] = data;
    _bump(entity, id, 'upsert', data);
    return true;
  }

  void _delete(String entity, String id) {
    if (_tables[entity]?.remove(id) != null) _bump(entity, id, 'delete', null);
  }

  void _bump(String entity, String id, String op, Map<String, dynamic>? data) {
    _head++;
    _feed['$entity|$id'] = _Entry(
      _head,
      entity,
      id,
      op,
      data == null ? null : _copy(data),
    );
  }

  static bool _sameIgnoringUpdatedAt(
    Map<String, dynamic> a,
    Map<String, dynamic> b,
  ) {
    final x = Map.of(a)..remove('updatedAt');
    final y = Map.of(b)..remove('updatedAt');
    return canonicalJson(x) == canonicalJson(y);
  }

  Map<String, dynamic>? _get(String entity, String? id) =>
      id == null ? null : _tables[entity]?[id.toLowerCase()];

  String get _now => _iso(clock());

  String _rowId(String entity, Map<String, dynamic> row) {
    final id = entity == 'student_credits' ? row['studentId'] : row['id'];
    if (id is! String) {
      throw ArgumentError('seedEntity($entity): data needs an id');
    }
    return id.toLowerCase();
  }

  // ---------------------------------------------------------------- validation

  static Never _invalid(String what) =>
      throw _Reject('validation_failed', what);

  static void _strict(Map<String, dynamic> p, Set<String> allowed) {
    for (final k in p.keys) {
      if (!allowed.contains(k)) _invalid('unknown key $k');
    }
  }

  static String _uuid(Object? v, String name) {
    if (v is String && _uuidRe.hasMatch(v)) return v.toLowerCase();
    _invalid('$name must be a uuid');
  }

  static String? _uuidOrNull(Object? v, String name) =>
      v == null ? null : _uuid(v, name);

  static String _str(Object? v, String name, {int min = 1, int max = 200}) {
    if (v is! String) _invalid('$name must be a string');
    final t = v.trim();
    if (t.length < min || t.length > max) _invalid('$name length');
    return t;
  }

  static String? _strOrNull(Object? v, String name, {int max = 200}) {
    if (v == null) return null;
    final t = _str(v, name, min: 0, max: max);
    return t.isEmpty ? null : t;
  }

  static String _enum(Object? v, Set<String> values, String name) {
    if (v is String && values.contains(v)) return v;
    _invalid('$name must be one of $values');
  }

  static String _money(Object? v, String name) {
    if (v is String && _moneyRe.hasMatch(v)) return Money.parse(v).toWire();
    _invalid('$name must be a money string');
  }

  static int _int(Object? v, String name, int min, int max) {
    if (v is int && v >= min && v <= max) return v;
    _invalid('$name must be an integer $min..$max');
  }

  static bool _bool(Object? v, String name) {
    if (v is bool) return v;
    _invalid('$name must be a boolean');
  }

  /// Commands carry canonical phones; any accepted input form is normalised, `""` is invalid.
  static String? _phone(Object? v, String name) {
    if (v == null) return null;
    if (v is! String || v.isEmpty) _invalid('$name: send null for no phone');
    return canonicalPhone(v) ?? _invalid('$name is not an Egyptian mobile');
  }

  static String _date(Object? v, String name) {
    if (v is String && _dateRe.hasMatch(v)) {
      final d = DateTime.tryParse('${v}T00:00:00Z');
      if (d != null && ymd(d) == v) return v;
    }
    _invalid('$name must be YYYY-MM-DD');
  }

  static String ymd(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// Tenant-local today. The fake's tenant time zone is Africa/Cairo, approximated as UTC+2.
  DateTime get _localToday {
    final l = clock().toUtc().add(const Duration(hours: 2));
    return DateTime.utc(l.year, l.month, l.day);
  }

  String _monthArg(Object? v) {
    final m = v is String ? _monthRe.firstMatch(v) : null;
    if (m == null) _invalid('month must be YYYY-MM');
    final idx = int.parse(m.group(1)!) * 12 + int.parse(m.group(2)!);
    final t = _localToday;
    if (idx < 2020 * 12 + 1 || idx > t.year * 12 + t.month + 2) {
      _invalid('month out of range');
    }
    return v as String;
  }

  static Map<String, dynamic> _fields(
    Map<String, dynamic> p,
    Set<String> allowed,
  ) {
    final f = p['fields'];
    if (f is! Map || f.isEmpty) _invalid('fields must be a non-empty object');
    final fields = f.cast<String, dynamic>();
    _strict(fields, allowed);
    return fields;
  }

  DateTime _effectiveTs(DateTime clientTs) {
    final cap = clock().toUtc().add(const Duration(minutes: 5));
    return clientTs.isAfter(cap) ? cap : clientTs;
  }

  // ---------------------------------------------------------------- defaults

  Map<String, dynamic> _defaultProfile() => {
    'id': tenantId,
    'displayName': 'المدرّس',
    'honorific': 'ustaz',
    'gender': 'male',
    'subjects': <String>[],
    'gradesTaught': <String>[],
    'timezone': 'Africa/Cairo',
    'currency': 'EGP',
    'contactPhone': null,
    'slogan': null,
    'bio': null,
    'registrationOpen': false,
    'dailySummaryEnabled': true,
    'dailySummaryHour': 21,
    'quietHoursStart': null,
    'quietHoursEnd': null,
    'billing': {
      'mode': 'monthly',
      'billDay': 1,
      'halfMonthThreshold': 15,
      'graceDays': 0,
      'siblingDiscountPercent': '0.00',
      'exemptionReasons': <Object>[],
    },
  };

  Map<String, dynamic> _withDefaults(String entity, Map<String, dynamic> d) {
    final now = _now;
    final Map<String, dynamic> base = switch (entity) {
      'students' => {
        'cardCode': newCardCode(),
        'name': 'طالب',
        'phone': null,
        'parentName': null,
        'parentPhone': null,
        'groupId': null,
        'discountType': 'none',
        'discountValue': '0.00',
        'discountIsPercent': true,
        'exemptionReason': null,
        'familyId': null,
        'isPrivate': false,
        'customMonthlyFee': null,
        'privateSchedule': null,
        'status': 'active',
        'notes': null,
        'joinDate': ymd(_localToday),
        'deletedAt': null,
        'updatedAt': now,
      },
      'groups' => {
        'name': 'مجموعة',
        'subject': 'رياضيات',
        'stage': 'secondary',
        'gradeYear': '1st_secondary',
        'schedule': <Object>[],
        'maxStudents': null,
        'billingMode': 'monthly',
        'pricePerMonth': '0.00',
        'pricePerSession': '0.00',
        'isOnline': false,
        'color': null,
        'sortOrder': 0,
        'status': 'active',
      },
      'invoices' => _invoiceDefaults(d),
      'pending_registrations' => {
        'name': 'طالب',
        'gradeYear': '1st_secondary',
        'phone': null,
        'parentPhone': '01112345678',
        'areaName': 'المنطقة',
        'exemptionReason': null,
        'submittedAt': now,
      },
      'exams' => _examDefaults(),
      'teacher_profiles' => _defaultProfile(),
      _ => const {},
    };
    return {...base, ...d};
  }

  Map<String, dynamic> _invoiceDefaults(Map<String, dynamic> d) {
    final month = (d['month'] as String?) ?? ym(_localToday);
    final net = (d['net'] as String?) ?? (d['gross'] as String?) ?? '0.00';
    return {
      'groupId': null,
      'mode': 'monthly',
      'sessionCount': null,
      'pricing': {'mode': 'monthly'},
      'gross': net,
      'discount': '0.00',
      'adjustmentsTotal': '0.00',
      'net': net,
      'collected': '0.00',
      'overpaid': '0.00',
      'remaining': net,
      'status': Money.parse(net).piastres == 0 ? 'paid' : 'pending',
      'lastReopenTs': null,
      'issuedOn': '$month-01',
      'dueOn': _lastDay(month),
      'origin': 'manual',
      'cancelledAt': null,
      'cancelReason': null,
      'updatedAt': _now,
    };
  }

  static String ym(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}';

  static String _lastDay(String month) {
    final y = int.parse(month.substring(0, 4));
    final m = int.parse(month.substring(5, 7));
    return ymd(DateTime.utc(y, m + 1, 0));
  }

  Map<String, dynamic> _examDefaults() => {
    'groupId': null,
    'kind': 'online',
    'title': 'امتحان',
    'subject': 'رياضيات',
    'term': null,
    'examDate': ymd(_localToday),
    'durationMinutes': 30,
    'shuffleQuestions': false,
    'shuffleOptions': false,
    'allowBack': true,
    'questionsPerStudent': null,
    'essaysPerStudent': null,
    'participantStudentIds': <String>[],
    'smartStudents': <Object>[],
    'bonusStudentIds': <String>[],
    'showWrongAnswersStudentIds': <String>[],
    'essayGraders': <Object>[],
    'status': 'draft',
    'questionsHash': null,
    'essaysHash': null,
    'questionCount': 0,
    'essayCount': 0,
    'bonusCount': 0,
    'marksPool': '0.00',
    'createdAt': _now,
    'updatedAt': _now,
  };

  void _ensureAccessCodes(String studentId) {
    accessCodes.putIfAbsent(
      studentId,
      () => {'parent': newAccessCodeRaw(), 'student': newAccessCodeRaw()},
    );
  }

  /// 12 random Crockford chars (a family access code before formatting).
  static String newAccessCodeRaw() =>
      (newCardCode() + newCardCode()).substring(0, 12);

  // ---------------------------------------------------------------- students & groups

  static const _studentFields = {
    'name',
    'phone',
    'parentName',
    'parentPhone',
    'groupId',
    'discountType',
    'discountValue',
    'discountIsPercent',
    'exemptionReason',
    'familyId',
    'isPrivate',
    'customMonthlyFee',
    'privateSchedule',
    'notes',
    'joinDate',
    'status',
  };

  /// Normalises the student fields present in [f] (create and patch share the types).
  Map<String, dynamic> _studentValues(Map<String, dynamic> f) {
    final out = <String, dynamic>{};
    for (final e in f.entries) {
      final v = e.value;
      out[e.key] = switch (e.key) {
        'name' => _str(v, 'name'),
        'phone' || 'parentPhone' => _phone(v, e.key),
        'parentName' => _strOrNull(v, 'parentName'),
        'groupId' => _uuidOrNull(v, 'groupId'),
        'discountType' => _enum(v, _discountTypes, 'discountType'),
        'discountValue' => _money(v, 'discountValue'),
        'discountIsPercent' || 'isPrivate' => _bool(v, e.key),
        'exemptionReason' => _strOrNull(v, 'exemptionReason', max: 100),
        'familyId' => _uuidOrNull(v, 'familyId'),
        'customMonthlyFee' => v == null ? null : _money(v, 'customMonthlyFee'),
        'privateSchedule' =>
          v == null ? null : (v is List ? v : _invalid('privateSchedule')),
        'notes' => _strOrNull(v, 'notes', max: 2000),
        'joinDate' => _date(v, 'joinDate'),
        'status' => _enum(v, _studentStatuses, 'status'),
        _ => _invalid('unknown key ${e.key}'),
      };
    }
    return out;
  }

  void _requireLiveGroup(String? groupId) {
    if (groupId == null) return;
    final g = _get('groups', groupId);
    if (g == null || g['status'] == 'deleted') {
      throw _Reject('not_found', 'group not found');
    }
  }

  _Applied _studentCreate(_Ctx c) {
    final p = c.payload;
    _strict(p, {'id', 'cardCode', ..._studentFields});
    return _createStudent(p, c);
  }

  _Applied _createStudent(Map<String, dynamic> p, _Ctx c) {
    final id = _uuid(p['id'], 'id');
    final card = p['cardCode'];
    if (card is! String || !_cardRe.hasMatch(card)) _invalid('cardCode');
    if (!p.containsKey('name')) _invalid('name is required');
    final values = _studentValues(
      Map.of(p)
        ..remove('id')
        ..remove('cardCode'),
    );
    if (_get('students', id) != null) {
      throw _Reject('already_exists', 'student exists');
    }
    _requireLiveGroup(values['groupId'] as String?);
    final row = _withDefaults('students', {'id': id, ...values});
    row['updatedAt'] = _now;
    final taken = (_tables['students'] ?? const {}).values.any(
      (s) => s['cardCode'] == card,
    );
    var code = card;
    while (taken &&
        (_tables['students'] ?? const {}).values.any(
          (s) => s['cardCode'] == code,
        )) {
      code = newCardCode();
    }
    row['cardCode'] = code;
    _put('students', id, row);
    _ensureAccessCodes(id);
    return _Applied(id, taken ? {'cardCode': code} : null);
  }

  _Applied _studentPatch(_Ctx c) {
    final p = c.payload;
    _strict(p, {'id', 'fields'});
    final id = _uuid(p['id'], 'id');
    final values = _studentValues(_fields(p, _studentFields));
    final cur = _get('students', id);
    if (cur == null) throw _Reject('not_found', 'student not found');
    if (cur['deletedAt'] != null) {
      throw _Reject('entity_deleted', 'student deleted');
    }
    if (values.containsKey('groupId')) {
      _requireLiveGroup(values['groupId'] as String?);
    }
    _put('students', id, {...cur, ...values, 'updatedAt': _now});
    return _Applied(id);
  }

  static const _groupFields = {
    'name',
    'subject',
    'stage',
    'gradeYear',
    'schedule',
    'maxStudents',
    'billingMode',
    'pricePerMonth',
    'pricePerSession',
    'isOnline',
    'color',
    'sortOrder',
  };

  Map<String, dynamic> _groupValues(Map<String, dynamic> f) => {
    for (final e in f.entries)
      e.key: switch (e.key) {
        'name' => _str(e.value, 'name'),
        'subject' => _str(e.value, 'subject', max: 100),
        'stage' => _enum(e.value, _stages, 'stage'),
        'gradeYear' => _str(e.value, 'gradeYear', max: 40),
        'schedule' => e.value is List ? e.value : _invalid('schedule'),
        'maxStudents' => _int(e.value, 'maxStudents', 1, 10000),
        'billingMode' => _enum(e.value, {
          'monthly',
          'per_session',
        }, 'billingMode'),
        'pricePerMonth' || 'pricePerSession' => _money(e.value, e.key),
        'isOnline' => _bool(e.value, 'isOnline'),
        'color' =>
          e.value == null ||
                  (e.value is String && _colorRe.hasMatch(e.value as String))
              ? e.value
              : _invalid('color must be #RRGGBB uppercase'),
        'sortOrder' => _int(e.value, 'sortOrder', 0, 100000),
        _ => _invalid('unknown key ${e.key}'),
      },
  };

  static void _checkGrade(Map<String, dynamic> g) {
    final grade = g['gradeYear'];
    if (grade is String && !grade.endsWith('_${g['stage']}')) {
      _invalid('gradeYear must end in _<stage>');
    }
  }

  _Applied _groupCreate(_Ctx c) {
    final p = c.payload;
    _strict(p, {'id', ..._groupFields});
    final id = _uuid(p['id'], 'id');
    for (final k in ['name', 'subject', 'stage', 'gradeYear']) {
      if (!p.containsKey(k)) _invalid('$k is required');
    }
    final values = _groupValues(Map.of(p)..remove('id'));
    _checkGrade(values);
    if (_get('groups', id) != null) {
      throw _Reject('already_exists', 'group exists');
    }
    _put('groups', id, _withDefaults('groups', {'id': id, ...values}));
    return _Applied(id);
  }

  _Applied _groupPatch(_Ctx c) {
    final p = c.payload;
    _strict(p, {'id', 'fields'});
    final id = _uuid(p['id'], 'id');
    final values = _groupValues(_fields(p, _groupFields));
    final cur = _get('groups', id);
    if (cur == null) throw _Reject('not_found', 'group not found');
    if (cur['status'] == 'deleted') {
      throw _Reject('entity_deleted', 'group deleted');
    }
    final merged = {...cur, ...values};
    _checkGrade(merged);
    _put('groups', id, merged);
    return _Applied(id);
  }

  // ---------------------------------------------------------------- attendance / homework

  _Applied _sessionMark(_Ctx c, SessionKind kind) {
    final p = c.payload;
    _strict(p, {'studentId', 'groupId', 'date', 'status', 'notes'});
    final key = _sessionKey(p);
    final status = _enum(
      p['status'],
      kind == SessionKind.attendance ? _attendanceStatuses : _homeworkStatuses,
      'status',
    );
    final notes = _strOrNull(p['notes'], 'notes', max: 1000);
    final id = sessionRowId(kind, key.$1, key.$2, key.$3);
    _put(kind.name, id, {
      'id': id,
      'studentId': key.$1,
      'groupId': key.$2,
      'date': key.$3,
      'status': status,
      'notes': notes,
      'markedBy': c.actor.userId,
    });
    return _Applied(id);
  }

  _Applied _sessionClear(_Ctx c, SessionKind kind) {
    final p = c.payload;
    _strict(p, {'studentId', 'groupId', 'date'});
    final key = _sessionKey(p);
    final id = sessionRowId(kind, key.$1, key.$2, key.$3);
    _delete(kind.name, id);
    return _Applied(id);
  }

  /// `(studentId, groupId, date)`: date at most tomorrow (tenant-local); soft-deleted
  /// students and deleted groups are accepted, unknown ones are `not_found`.
  (String, String, String) _sessionKey(Map<String, dynamic> p) {
    final student = _uuid(p['studentId'], 'studentId');
    final group = _uuid(p['groupId'], 'groupId');
    final date = _date(p['date'], 'date');
    final tomorrow = _localToday.add(const Duration(days: 1));
    if (DateTime.parse('${date}T00:00:00Z').isAfter(tomorrow)) {
      _invalid('date is more than one day ahead');
    }
    if (_get('students', student) == null || _get('groups', group) == null) {
      throw _Reject('not_found', 'student or group not found');
    }
    return (student, group, date);
  }

  // ---------------------------------------------------------------- entity.delete

  _Applied _entityDelete(_Ctx c) {
    final p = c.payload;
    _strict(p, {'entity', 'id'});
    final entity = _enum(p['entity'], {
      'group',
      'student',
      'lesson',
      'question',
      'exam',
    }, 'entity');
    var id = _uuid(p['id'], 'id');
    final perm = switch (entity) {
      'group' => 'edit_groups',
      'student' => 'delete_students',
      _ => 'create_exams',
    };
    if (!c.actor.has(perm)) {
      throw _Reject('forbidden', 'Missing permission $perm');
    }
    switch (entity) {
      case 'group':
        final g = _get('groups', id) ?? (throw _Reject('not_found'));
        _put('groups', id, {...g, 'status': 'deleted'});
      case 'student':
        final s = _get('students', id) ?? (throw _Reject('not_found'));
        if (s['deletedAt'] == null) {
          _put('students', id, {...s, 'deletedAt': _now, 'updatedAt': _now});
        }
      case 'lesson':
        id = _lessonAliases[id] ?? id;
        if (_get('lessons', id) == null) throw _Reject('not_found');
        _delete('lessons', id);
        _lessonAliases.removeWhere((_, v) => v == id);
      case 'question':
        final q = _get('question_bank', id) ?? (throw _Reject('not_found'));
        if (q['deletedAt'] == null) {
          _put('question_bank', id, {
            ...q,
            'deletedAt': _now,
            'updatedAt': _now,
          });
        }
      case 'exam':
        final e = _get('exams', id) ?? (throw _Reject('not_found'));
        _put('exams', id, {...e, 'status': 'deleted', 'updatedAt': _now});
    }
    return _Applied(id);
  }

  // ---------------------------------------------------------------- registrations

  _Applied _registrationDismiss(_Ctx c) {
    _strict(c.payload, {'id'});
    final id = _uuid(c.payload['id'], 'id');
    if (_get('pending_registrations', id) == null) throw _Reject('not_found');
    _delete('pending_registrations', id);
    return _Applied(id);
  }

  _Applied _registrationConvert(_Ctx c) {
    _strict(c.payload, {'id', 'student'});
    final id = _uuid(c.payload['id'], 'id');
    final s = c.payload['student'];
    if (s is! Map) _invalid('student must be an object');
    final student = s.cast<String, dynamic>();
    _strict(student, {'id', 'cardCode', ..._studentFields});
    if (_get('pending_registrations', id) == null) {
      throw _Reject('not_found', 'registration not found');
    }
    final a = _createStudent({
      ...student,
      'id': student['id'] ?? newId(),
      'cardCode': student['cardCode'] ?? newCardCode(),
    }, c);
    _delete('pending_registrations', id);
    return _Applied(a.entityId);
  }

  // ---------------------------------------------------------------- lessons & questions

  static const _lessonFields = {
    'subject',
    'stage',
    'gradeYear',
    'term',
    'name',
    'sortOrder',
  };

  Map<String, dynamic> _lessonValues(Map<String, dynamic> f) => {
    for (final e in f.entries)
      e.key: switch (e.key) {
        'subject' => _str(e.value, 'subject', max: 100),
        'stage' => _enum(e.value, _stages, 'stage'),
        'gradeYear' =>
          e.value == null ? null : _str(e.value, 'gradeYear', max: 40),
        'term' =>
          e.value == null ? null : _enum(e.value, {'term1', 'term2'}, 'term'),
        'name' => _str(e.value, 'name'),
        'sortOrder' => _int(e.value, 'sortOrder', 0, 100000),
        _ => _invalid('unknown key ${e.key}'),
      },
  };

  static String _lessonKey(Map<String, dynamic> l) =>
      '${(l['subject'] as String).toLowerCase()}|${l['stage']}|${l['gradeYear']}|${l['term']}|${(l['name'] as String).toLowerCase()}';

  /// Natural key `(subject, stage, gradeYear, term, name)`, case-insensitive on subject and
  /// name; a duplicate answers the canonical id and records the sent id as an alias.
  _Applied _lessonCreate(_Ctx c) {
    final p = c.payload;
    _strict(p, {'id', ..._lessonFields});
    final id = _uuid(p['id'], 'id');
    for (final k in ['subject', 'stage', 'name']) {
      if (!p.containsKey(k)) _invalid('$k is required');
    }
    final row = {
      'id': id,
      'gradeYear': null,
      'term': null,
      'sortOrder': 0,
      ..._lessonValues(Map.of(p)..remove('id')),
    };
    _checkGrade(row);
    final alias = _lessonAliases[id];
    if (alias != null) return _Applied(alias, {'canonicalId': alias});
    if (_get('lessons', id) != null) {
      throw _Reject('already_exists', 'lesson exists');
    }
    final key = _lessonKey(row);
    for (final l in (_tables['lessons'] ?? const {}).values) {
      if (_lessonKey(l) == key) {
        final canonical = l['id'] as String;
        _lessonAliases[id] = canonical;
        return _Applied(canonical, {'canonicalId': canonical});
      }
    }
    _put('lessons', id, row);
    return _Applied(id);
  }

  _Applied _lessonPatch(_Ctx c) {
    final p = c.payload;
    _strict(p, {'id', 'fields'});
    final sent = _uuid(p['id'], 'id');
    final id = _lessonAliases[sent] ?? sent;
    final values = _lessonValues(_fields(p, _lessonFields));
    final cur = _get('lessons', id) ?? (throw _Reject('not_found'));
    final merged = {...cur, ...values};
    _checkGrade(merged);
    _put('lessons', id, merged);
    return _Applied(id, id == sent ? null : {'canonicalId': id});
  }

  static const _questionFields = {
    'subject',
    'stage',
    'type',
    'difficulty',
    'gradeYear',
    'term',
    'lessonId',
    'text',
    'textAr',
    'imageId',
    'explanation',
    'explanationImageId',
    'tags',
    'defaultMarks',
    'optionCount',
    'correctOptions',
    'options',
    'optionsAr',
    'optionsInImage',
    'acceptedAnswers',
  };

  Map<String, dynamic> _questionRow(Map<String, dynamic> row) {
    _enum(row['type'], {'mcq', 'numeric', 'essay'}, 'type');
    _enum(row['difficulty'], {'easy', 'medium', 'hard'}, 'difficulty');
    _enum(row['stage'], _stages, 'stage');
    _str(row['subject'], 'subject', max: 100);
    if (row['text'] == null &&
        row['textAr'] == null &&
        row['imageId'] == null) {
      _invalid('one of text, textAr, imageId is required');
    }
    final lesson = row['lessonId'];
    if (lesson != null) {
      final l = _uuid(lesson, 'lessonId');
      final canonical = _lessonAliases[l] ?? l;
      if (_get('lessons', canonical) == null) {
        throw _Reject('not_found', 'lesson not found');
      }
      row['lessonId'] = canonical;
    }
    return row;
  }

  _Applied _questionCreate(_Ctx c) {
    final p = c.payload;
    _strict(p, {'id', ..._questionFields});
    final id = _uuid(p['id'], 'id');
    final row = _questionRow({
      'id': id,
      'gradeYear': null,
      'term': null,
      'lessonId': null,
      'text': null,
      'textAr': null,
      'imageId': null,
      'optionCount': null,
      'options': null,
      'optionsAr': null,
      'optionsInImage': false,
      'correctOptions': null,
      'acceptedAnswers': null,
      'explanation': null,
      'explanationImageId': null,
      'tags': <String>[],
      'defaultMarks': '1.00',
      'timesUsed': 0,
      'deletedAt': null,
      ...Map.of(p)..remove('id'),
      'updatedAt': _now,
    });
    if (_get('question_bank', id) != null) throw _Reject('already_exists');
    _put('question_bank', id, row);
    return _Applied(id);
  }

  _Applied _questionPatch(_Ctx c) {
    final p = c.payload;
    _strict(p, {'id', 'fields'});
    final id = _uuid(p['id'], 'id');
    final fields = _fields(p, _questionFields);
    final cur = _get('question_bank', id) ?? (throw _Reject('not_found'));
    if (cur['deletedAt'] != null) throw _Reject('entity_deleted');
    _put(
      'question_bank',
      id,
      _questionRow({...cur, ...fields, 'updatedAt': _now}),
    );
    return _Applied(id);
  }

  // ---------------------------------------------------------------- exams

  static const _examFields = {
    'kind',
    'groupId',
    'title',
    'subject',
    'term',
    'examDate',
    'durationMinutes',
  };
  static const _examSettings = {
    'shuffleQuestions',
    'shuffleOptions',
    'allowBack',
    'questionsPerStudent',
    'essaysPerStudent',
    'participantStudentIds',
    'bonusStudentIds',
    'showWrongAnswersStudentIds',
    'smartStudents',
    'essayGraders',
  };
  static const _lockedKeys = {
    'kind',
    'questionsPerStudent',
    'essaysPerStudent',
    'smartStudents',
    'bonusStudentIds',
    'shuffleQuestions',
    'shuffleOptions',
  };

  Map<String, dynamic> _examValues(Map<String, dynamic> f) {
    final out = <String, dynamic>{};
    for (final e in f.entries) {
      out[e.key] = switch (e.key) {
        'kind' => _enum(e.value, {'online', 'paper'}, 'kind'),
        'groupId' => _uuid(e.value, 'groupId'),
        'title' => _str(e.value, 'title'),
        'subject' => _str(e.value, 'subject', max: 100),
        'term' =>
          e.value == null ? null : _enum(e.value, {'term1', 'term2'}, 'term'),
        'examDate' => _date(e.value, 'examDate'),
        'durationMinutes' => _int(e.value, 'durationMinutes', 1, 600),
        _ when _examSettings.contains(e.key) => e.value,
        _ => _invalid('unknown key ${e.key}'),
      };
    }
    if (out.containsKey('groupId')) _requireLiveGroup(out['groupId'] as String);
    return out;
  }

  _Applied _examCreate(_Ctx c) {
    final p = c.payload;
    _strict(p, {'id', 'settings', ..._examFields});
    final id = _uuid(p['id'], 'id');
    for (final k in [
      'kind',
      'groupId',
      'title',
      'subject',
      'examDate',
      'durationMinutes',
    ]) {
      if (!p.containsKey(k)) _invalid('$k is required');
    }
    final settings = p['settings'];
    if (settings != null && settings is! Map) {
      _invalid('settings must be an object');
    }
    final s = (settings as Map? ?? const {}).cast<String, dynamic>();
    _strict(s, _examSettings);
    if (_get('exams', id) != null) throw _Reject('already_exists');
    final values = _examValues({
      ...Map.of(p)
        ..remove('id')
        ..remove('settings'),
      ...s,
    });
    _put('exams', id, {..._examDefaults(), 'id': id, ...values});
    return _Applied(id);
  }

  _Applied _examPatch(_Ctx c) {
    final p = c.payload;
    _strict(p, {'id', 'fields'});
    final id = _uuid(p['id'], 'id');
    final fields = _fields(p, {..._examFields, ..._examSettings});
    final cur = _get('exams', id) ?? (throw _Reject('not_found'));
    if (cur['status'] == 'deleted') throw _Reject('entity_deleted');
    final values = _examValues(fields);
    if (cur['status'] != 'draft' && cur['status'] != 'ready') {
      for (final k in _lockedKeys) {
        if (values.containsKey(k) &&
            canonicalJson(values[k]) != canonicalJson(cur[k])) {
          throw _Reject('exam_locked', '$k cannot change now');
        }
      }
    }
    _put('exams', id, {...cur, ...values, 'updatedAt': _now});
    return _Applied(id);
  }

  _Applied _examSetStatus(_Ctx c) {
    final p = c.payload;
    _strict(p, {'examId', 'status'});
    final id = _uuid(p['examId'], 'examId');
    final to = _enum(p['status'], _examStatuses, 'status');
    final cur = _get('exams', id) ?? (throw _Reject('not_found'));
    final from = cur['status'] as String;
    if (from == 'deleted') throw _Reject('entity_deleted');
    if (from == to) return _Applied(id);
    if (!_transitionAllowed(from, to, cur['kind'] as String)) {
      throw _Reject('invalid_transition', '$from -> $to');
    }
    _put('exams', id, {...cur, 'status': to, 'updatedAt': _now});
    return _Applied(id);
  }

  /// Stores every distinct payload; the same payload under another command id is
  /// `data: {duplicate: true}`. The result row follows the winning submission by
  /// `(attempt, revision, payload hash)`. Grading is not modelled: totals are zero.
  _Applied _resultSubmit(_Ctx c) {
    final p = c.payload;
    _strict(p, {
      'examId',
      'studentId',
      'attempt',
      'revision',
      'status',
      'answers',
      'startedAt',
      'submittedAt',
      'timeTakenSeconds',
      'blockedReason',
      'tabSwitches',
    });
    final examId = _uuid(p['examId'], 'examId');
    final studentId = _uuid(p['studentId'], 'studentId');
    _int(p['attempt'], 'attempt', 0, 20);
    _int(p['revision'], 'revision', 0, 1000000);
    _enum(p['status'], {
      'in_progress',
      'submitted',
      'timed_out',
      'blocked',
    }, 'status');
    final answers = p['answers'];
    if (answers is! List || answers.length > 300) _invalid('answers');
    final started = p['startedAt'];
    if (started is! String || !_tsRe.hasMatch(started)) _invalid('startedAt');
    final exam = _get('exams', examId);
    if (exam == null || _get('students', studentId) == null) {
      throw _Reject('not_found', 'exam or student not found');
    }
    final sorted = [for (final a in answers) (a as Map).cast<String, dynamic>()]
      ..sort((a, b) => '${a['questionId']}'.compareTo('${b['questionId']}'));
    final hash = sha256
        .convert(utf8.encode(canonicalJson({...p, 'answers': sorted})))
        .toString();
    final key = '$examId|$studentId';
    final subs = _submissions.putIfAbsent(key, () => []);
    if (subs.any((s) => s['hash'] == hash)) {
      return _Applied(examResultId(examId, studentId), {'duplicate': true});
    }
    subs.add({'id': c.commandId, 'hash': hash, 'payload': _copy(p)});
    final win = subs.reduce((a, b) => _beats(b, a) ? b : a);
    final wp = (win['payload'] as Map).cast<String, dynamic>();
    final id = examResultId(examId, studentId);
    final wAnswers = [
      for (final a in (wp['answers'] as List))
        (a as Map).cast<String, dynamic>(),
    ]..sort((a, b) => '${a['questionId']}'.compareTo('${b['questionId']}'));
    final participants = (exam['participantStudentIds'] as List? ?? const [])
        .cast<String>();
    final student = _get('students', studentId)!;
    final offRoster = participants.isEmpty
        ? student['groupId'] != exam['groupId']
        : !participants.contains(studentId);
    final tabSwitches = wp['tabSwitches'] as List? ?? const [];
    final old = _get('exam_results', id);
    final row = <String, dynamic>{
      'id': id,
      'examId': examId,
      'studentId': studentId,
      'source': 'online',
      'attempt': wp['attempt'],
      'revision': wp['revision'],
      'status': wp['status'],
      'answers': [
        for (final a in wAnswers)
          {
            'questionId': a['questionId'],
            'selectedOption': a['selectedOption'],
            'numericAnswer': a['numericAnswer'],
            'numericMarkedCorrect': null,
            'textAnswer': a['textAnswer'],
            'photoIds': a['photoIds'] ?? const <String>[],
            'answeredAt': a['answeredAt'],
            'isCorrect': null,
            'awardedMarks': null,
            'feedback': null,
            'gradedBy': null,
            'gradedAt': null,
          },
      ],
      'unknownAnswerIds': <String>[],
      'startedAt': _iso(DateTime.parse(wp['startedAt'] as String)),
      'submittedAt': wp['submittedAt'] == null
          ? null
          : _iso(DateTime.parse(wp['submittedAt'] as String)),
      'timeTakenSeconds': wp['timeTakenSeconds'],
      'blockedReason': wp['blockedReason'],
      'tabSwitches': tabSwitches,
      'tabSwitchCount': tabSwitches
          .where((t) => t is Map && t['event'] == 'hidden')
          .length,
      'offRoster': offRoster,
      'totalMarks': '0.00',
      'autoScore': '0.00',
      'essayScore': '0.00',
      'score': '0.00',
      'bonusEarned': '0.00',
      'manualBonus': '0.00',
      'bonus': '0.00',
      'effectiveScore': '0.00',
      'percentage': '0.00',
      'rank': null,
      'essayState': 'none',
      'essaysTotal': 0,
      'essaysGraded': 0,
      'approvedBy': null,
      'approvedAt': null,
      'familyVisible': false,
      'familyVisibleAt': old?['familyVisibleAt'],
      'updatedAt': _now,
    };
    _put('exam_results', id, row);
    return _Applied(id, {
      'status': row['status'],
      'score': '0.00',
      'totalMarks': '0.00',
      'percentage': '0.00',
      'essayState': 'none',
    });
  }

  static bool _beats(Map<String, dynamic> a, Map<String, dynamic> b) {
    final pa = a['payload'] as Map;
    final pb = b['payload'] as Map;
    for (final k in ['attempt', 'revision']) {
      final d = (pa[k] as int).compareTo(pb[k] as int);
      if (d != 0) return d > 0;
    }
    return (a['hash'] as String).compareTo(b['hash'] as String) > 0;
  }

  // ---------------------------------------------------------------- profile & links

  static const _billingKeys = {
    'billingMode': 'mode',
    'billDay': 'billDay',
    'halfMonthThreshold': 'halfMonthThreshold',
    'graceDays': 'graceDays',
    'siblingDiscountPercent': 'siblingDiscountPercent',
    'exemptionReasons': 'exemptionReasons',
  };
  static const _profileKeys = {
    'displayName',
    'honorific',
    'gender',
    'subjects',
    'gradesTaught',
    'timezone',
    'currency',
    'contactPhone',
    'slogan',
    'bio',
    'registrationOpen',
    'dailySummaryEnabled',
    'dailySummaryHour',
    'quietHoursStart',
    'quietHoursEnd',
  };

  /// Billing fields are sent flat and stored nested under `billing`;
  /// `siblingDiscountPercent` is a JSON number on the wire and a 2-decimal string in the feed.
  _Applied _profilePatch(_Ctx c) {
    _strict(c.payload, {'fields'});
    final fields = _fields(c.payload, {..._profileKeys, ..._billingKeys.keys});
    final cur = _get('teacher_profiles', tenantId)!;
    final next = _copy(cur);
    final billing = (next['billing'] as Map).cast<String, dynamic>();
    for (final e in fields.entries) {
      final v = e.value;
      switch (e.key) {
        case 'displayName':
          next['displayName'] = _str(v, 'displayName');
        case 'honorific':
          next['honorific'] = _enum(v, {
            'mister',
            'ustaz',
            'miss',
            'ustaza',
          }, 'honorific');
        case 'gender':
          next['gender'] = _enum(v, {'male', 'female'}, 'gender');
        case 'contactPhone':
          next['contactPhone'] = _phone(v, 'contactPhone');
        case 'billingMode':
          billing['mode'] = _enum(v, {'monthly', 'per_session'}, 'billingMode');
        case 'billDay':
        case 'halfMonthThreshold':
          billing[e.key] = _int(v, e.key, 1, 28);
        case 'graceDays':
          billing['graceDays'] = _int(v, 'graceDays', 0, 27);
        case 'siblingDiscountPercent':
          if (v is! num || v < 0 || v > 100) _invalid('siblingDiscountPercent');
          final hundredths = (v * 100).round();
          if ((v * 100 - hundredths).abs() > 1e-6) {
            _invalid('at most 2 decimals');
          }
          billing['siblingDiscountPercent'] = Money(hundredths).toWire();
        case 'exemptionReasons':
          billing['exemptionReasons'] = v is List
              ? v
              : _invalid('exemptionReasons');
        default:
          next[e.key] = v;
      }
    }
    final male = {'mister', 'ustaz'}.contains(next['honorific']);
    if ((next['gender'] == 'male') != male) {
      _invalid('honorific and gender disagree');
    }
    next['billing'] = billing;
    _put('teacher_profiles', tenantId, next);
    return _Applied(tenantId);
  }

  Map<String, dynamic>? _linkByPlatform(String platform) {
    for (final l in (_tables['teacher_links'] ?? const {}).values) {
      if (l['platform'] == platform) return l;
    }
    return null;
  }

  _Applied _linkSet(_Ctx c) {
    final p = c.payload;
    _strict(p, {'platform', 'url', 'sortOrder'});
    final platform = _enum(p['platform'], _platforms, 'platform');
    final url = _str(p['url'], 'url', max: 500);
    final uri = Uri.tryParse(url);
    if (!url.startsWith('https://') || uri == null || uri.host.isEmpty) {
      _invalid('url must be https:// with a host');
    }
    final sort = p.containsKey('sortOrder')
        ? _int(p['sortOrder'], 'sortOrder', 0, 1000)
        : null;
    final cur = _linkByPlatform(platform);
    final id = (cur?['id'] as String?) ?? newId();
    _put('teacher_links', id, {
      'id': id,
      'platform': platform,
      'url': url,
      'sortOrder': sort ?? cur?['sortOrder'] ?? 0,
    });
    return _Applied(id);
  }

  _Applied _linkDelete(_Ctx c) {
    _strict(c.payload, {'platform'});
    final platform = _enum(c.payload['platform'], _platforms, 'platform');
    final cur = _linkByPlatform(platform) ?? (throw _Reject('not_found'));
    _delete('teacher_links', cur['id'] as String);
    return _Applied(cur['id'] as String);
  }

  // ---------------------------------------------------------------- money

  /// Creates `(studentId, month)` from the student's group monthly price (no discounts,
  /// no per-session counting: not modelled).
  Map<String, dynamic> _ensureInvoice(
    String studentId,
    String month,
    String origin,
  ) {
    final id = invoiceId(studentId, month);
    final cur = _get('invoices', id);
    if (cur != null) return cur;
    final s = _get('students', studentId)!;
    final g = _get('groups', s['groupId'] as String?);
    final monthly = g == null || g['billingMode'] != 'per_session';
    final gross = g == null
        ? '0.00'
        : (monthly ? g['pricePerMonth'] as String : '0.00');
    final row = _withDefaults('invoices', {
      'id': id,
      'studentId': studentId,
      'month': month,
      'groupId': g?['id'],
      'mode': monthly ? 'monthly' : 'per_session',
      'sessionCount': monthly ? null : 0,
      'pricing': {
        'mode': monthly ? 'monthly' : 'per_session',
        'groupId': g?['id'],
        'unitPrice': g == null
            ? '0.00'
            : (monthly ? g['pricePerMonth'] : g['pricePerSession']),
      },
      'gross': gross,
      'net': gross,
      'origin': origin,
    });
    _put('invoices', id, row);
    return row;
  }

  String _requireStudent(Object? v) {
    final id = _uuid(v, 'studentId');
    if (_get('students', id) == null) {
      throw _Reject('not_found', 'student not found');
    }
    return id;
  }

  Map<String, Object?> _invoiceData(String id) {
    final i = _get('invoices', id)!;
    return {
      'status': i['status'],
      'collected': i['collected'],
      'remaining': i['remaining'],
      'overpaid': i['overpaid'],
    };
  }

  Map<String, dynamic> _event(
    _Ctx c,
    String id,
    Map<String, dynamic> inv,
    String kind,
  ) => {
    'id': id,
    'studentId': inv['studentId'],
    'invoiceId': inv['id'],
    'month': inv['month'],
    'kind': kind,
    'amount': null,
    'method': null,
    'note': null,
    'seenCollected': null,
    'seenEventIds': null,
    'restoresEventId': null,
    'clientTs': _iso(c.clientTs),
    'effectiveTs': _iso(_effectiveTs(c.clientTs)),
    'receivedAt': _now,
    'actorId': c.actor.userId,
  };

  _Applied _paymentRecord(_Ctx c) {
    final p = c.payload;
    _strict(p, {'studentId', 'month', 'amount', 'method', 'note'});
    final studentId = _uuid(p['studentId'], 'studentId');
    final month = _monthArg(p['month']);
    final amount = _money(p['amount'], 'amount');
    final cents = Money.parse(amount).piastres;
    if (cents <= 0 || cents > 100000000) {
      _invalid('amount must be > 0 and <= 1000000.00');
    }
    final method = p['method'] == null
        ? 'cash'
        : _enum(p['method'], _methods, 'method');
    final note = _strOrNull(p['note'], 'note', max: 500);
    _requireStudent(studentId);
    if (_get('payment_events', c.commandId) != null) {
      throw _Reject('already_exists');
    }
    final inv = _ensureInvoice(studentId, month, 'payment');
    _put('payment_events', c.commandId, {
      ..._event(c, c.commandId, inv, 'payment'),
      'amount': amount,
      'method': method,
      'note': note,
    });
    _recompute(inv['id'] as String);
    return _Applied(inv['id'] as String, _invoiceData(inv['id'] as String));
  }

  _Applied _paymentReopen(_Ctx c) {
    final p = c.payload;
    _strict(p, {
      'studentId',
      'month',
      'seenCollected',
      'seenEventIds',
      'reason',
    });
    final studentId = _uuid(p['studentId'], 'studentId');
    final month = _monthArg(p['month']);
    final seenCollected = _money(p['seenCollected'], 'seenCollected');
    final seen = p['seenEventIds'];
    if (seen is! List || seen.length > 200) _invalid('seenEventIds');
    final ids = <String>{
      for (final s in seen) _uuid(s, 'seenEventIds'),
    }.toList();
    _strOrNull(p['reason'], 'reason', max: 500);
    _requireStudent(studentId);
    if (_get('payment_events', c.commandId) != null) {
      throw _Reject('already_exists');
    }
    final inv = _ensureInvoice(studentId, month, 'payment');
    _put('payment_events', c.commandId, {
      ..._event(c, c.commandId, inv, 'reopen'),
      'seenCollected': seenCollected,
      'seenEventIds': ids,
    });
    _recompute(inv['id'] as String);
    return _Applied(inv['id'] as String, _invoiceData(inv['id'] as String));
  }

  _Applied _invoiceCreate(_Ctx c) {
    _strict(c.payload, {'studentId', 'month'});
    final studentId = _uuid(c.payload['studentId'], 'studentId');
    final month = _monthArg(c.payload['month']);
    _requireStudent(studentId);
    final inv = _ensureInvoice(studentId, month, 'manual');
    return _Applied(inv['id'] as String, _invoiceData(inv['id'] as String));
  }

  Map<String, dynamic> _existingInvoice(Map<String, dynamic> p) {
    final studentId = _uuid(p['studentId'], 'studentId');
    final month = _monthArg(p['month']);
    _requireStudent(studentId);
    return _get('invoices', invoiceId(studentId, month)) ??
        (throw _Reject('not_found', 'invoice not found'));
  }

  _Applied _invoiceCancel(_Ctx c) {
    _strict(c.payload, {'studentId', 'month', 'reason'});
    _strOrNull(c.payload['reason'], 'reason');
    final inv = _existingInvoice(c.payload);
    final id = inv['id'] as String;
    if (inv['status'] != 'cancelled') {
      if (Money.parse(inv['collected'] as String).piastres > 0) {
        throw _Reject('invoice_has_payments', 'reopen the payments first');
      }
      _put('invoices', id, {
        ...inv,
        'status': 'cancelled',
        'cancelReason': 'manual',
        'cancelledAt': _now,
        'remaining': '0.00',
        'updatedAt': _now,
      });
      _recompute(id);
    }
    return _Applied(id, _invoiceData(id));
  }

  _Applied _invoiceUncancel(_Ctx c) {
    _strict(c.payload, {'studentId', 'month'});
    final inv = _existingInvoice(c.payload);
    final id = inv['id'] as String;
    if (inv['status'] == 'cancelled') {
      _put('invoices', id, {
        ...inv,
        'status': 'pending',
        'cancelReason': null,
        'cancelledAt': null,
        'updatedAt': _now,
      });
      _recompute(id);
    }
    return _Applied(id, _invoiceData(id));
  }

  _Applied _conflictResolve(_Ctx c) {
    _strict(c.payload, {'id', 'action'});
    final id = _uuid(c.payload['id'], 'id');
    final action = _enum(c.payload['action'], {
      'acknowledge',
      'restore_payment',
    }, 'action');
    final conflict =
        _get('money_conflicts', id) ?? (throw _Reject('not_found'));
    if (conflict['status'] != 'open') throw _Reject('conflict_not_open');
    final kind = conflict['kind'] as String;
    if (action == 'restore_payment' && kind != 'voided_payment') {
      _invalid('restore_payment needs a voided_payment conflict');
    }
    final invId = conflict['invoiceId'] as String?;
    final base = {
      ...conflict,
      'status': 'resolved',
      'resolvedBy': c.actor.userId,
      'resolvedAt': _now,
    };
    var resolution = 'acknowledged';
    final restored = <String>[];
    if (kind != 'voided_payment') {
      _put('money_conflicts', id, {
        ...base,
        'resolution': 'acknowledged',
        'acknowledgedAmount': conflict['amount'],
      });
    } else {
      final pending = _voidedSet(invId!).map((e) => e['id'] as String).toList();
      if (pending.isEmpty) {
        resolution = 'cleared';
        _put('money_conflicts', id, {...base, 'resolution': 'cleared'});
      } else if (action == 'acknowledge') {
        _put('money_conflicts', id, {
          ...base,
          'resolution': 'acknowledged',
          'acknowledgedEventIds': pending,
        });
      } else {
        resolution = 'payment_restored';
        final inv = _get('invoices', invId)!;
        final last = inv['lastReopenTs'] == null
            ? null
            : DateTime.parse(inv['lastReopenTs'] as String);
        var stamp = clock().toUtc();
        if (last != null && last.isAfter(stamp)) stamp = last;
        for (final eid in pending) {
          final e = _get('payment_events', eid)!;
          final rid = restoreEventId(c.commandId, eid);
          restored.add(rid);
          _put('payment_events', rid, {
            ...e,
            'id': rid,
            'method': 'restore',
            'restoresEventId': eid,
            'note': 'restored $id',
            'clientTs': _iso(stamp),
            'effectiveTs': _iso(stamp),
            'receivedAt': _now,
            'actorId': c.actor.userId,
          });
        }
        _put('money_conflicts', id, {
          ...base,
          'resolution': 'payment_restored',
        });
      }
    }
    if (invId != null) _recompute(invId);
    return _Applied(id, {
      'status': 'resolved',
      'resolution': resolution,
      'invoiceId': invId,
      'restoredPaymentEventIds': restored,
    });
  }

  List<Map<String, dynamic>> _eventsOf(String invoiceId) => [
    for (final e in (_tables['payment_events'] ?? const {}).values)
      if (e['invoiceId'] == invoiceId) e,
  ];

  static DateTime _ts(Object? v) => DateTime.parse(v as String);

  /// Each reopen's ordering time: `max(stored effectiveTs, newest seen event + 1 ms)` (R15).
  List<(Map<String, dynamic>, DateTime)> _reopens(
    List<Map<String, dynamic>> events,
  ) {
    final byId = {for (final e in events) e['id']: e};
    return [
      for (final r in events.where((e) => e['kind'] == 'reopen'))
        (
          r,
          () {
            var t = _ts(r['effectiveTs']);
            for (final s in (r['seenEventIds'] as List).cast<String>()) {
              final e = byId[s];
              if (e == null ||
                  (e['kind'] != 'payment' && e['kind'] != 'credit')) {
                continue;
              }
              final after = _ts(
                e['effectiveTs'],
              ).add(const Duration(milliseconds: 1));
              if (after.isAfter(t)) t = after;
            }
            return t;
          }(),
        ),
    ];
  }

  DateTime? _lastReopen(List<Map<String, dynamic>> events) {
    DateTime? last;
    for (final (_, t) in _reopens(events)) {
      if (last == null || t.isAfter(last)) last = t;
    }
    return last;
  }

  /// Payment events that are voided and not seen, restored or acknowledged (R13).
  List<Map<String, dynamic>> _voidedSet(String invoiceId) {
    final events = _eventsOf(invoiceId);
    final last = _lastReopen(events);
    if (last == null) return const [];
    final reopens = _reopens(events);
    final restoredIds = {
      for (final e in events)
        if (e['restoresEventId'] != null) e['restoresEventId'],
    };
    final acknowledged = <String>{
      for (final c in (_tables['money_conflicts'] ?? const {}).values)
        if (c['invoiceId'] == invoiceId &&
            c['kind'] == 'voided_payment' &&
            c['resolution'] == 'acknowledged')
          ...((c['acknowledgedEventIds'] as List?) ?? const []).cast<String>(),
    };
    return [
      for (final e in events)
        if (e['kind'] == 'payment' &&
            _ts(e['effectiveTs']).isBefore(last) &&
            !reopens.any(
              (r) =>
                  _ts(e['effectiveTs']).isBefore(r.$2) &&
                  (r.$1['seenEventIds'] as List).contains(e['id']),
            ) &&
            !restoredIds.contains(e['id']) &&
            !acknowledged.contains(e['id']))
          e,
    ]..sort((a, b) => (a['id'] as String).compareTo(b['id'] as String));
  }

  /// Re-derives an invoice from its event set (a pure function of the set), then its
  /// conflicts and the student's credit.
  void _recompute(String id) {
    final inv = _get('invoices', id)!;
    final events = _eventsOf(id);
    final last = _lastReopen(events);
    var collected = 0;
    for (final e in events) {
      if (e['kind'] != 'payment' && e['kind'] != 'credit') continue;
      if (last == null || !_ts(e['effectiveTs']).isBefore(last)) {
        collected += Money.parse(e['amount'] as String).piastres;
      }
    }
    final net = Money.parse(inv['net'] as String).piastres;
    final cancelled = inv['status'] == 'cancelled';
    final overpaid = cancelled
        ? collected
        : (collected > net ? collected - net : 0);
    final remaining = cancelled ? 0 : (net > collected ? net - collected : 0);
    final status = cancelled
        ? 'cancelled'
        : collected >= net
        ? 'paid'
        : collected > 0
        ? 'partial'
        : 'pending';
    _put('invoices', id, {
      ...inv,
      'collected': Money(collected).toWire(),
      'overpaid': Money(overpaid).toWire(),
      'remaining': Money(remaining).toWire(),
      'status': status,
      'lastReopenTs': last == null ? null : _iso(last),
      'updatedAt': _now,
    });
    _syncOverpayment(inv, overpaid);
    _syncVoided(inv);
    _syncCredit(inv['studentId'] as String);
  }

  Iterable<Map<String, dynamic>> _conflicts(String invoiceId, String kind) =>
      (_tables['money_conflicts'] ?? const {}).values.where(
        (c) => c['invoiceId'] == invoiceId && c['kind'] == kind,
      );

  Map<String, dynamic> _newConflict(
    Map<String, dynamic> inv,
    String kind,
    int amount,
  ) => {
    'id': newId(),
    'studentId': inv['studentId'],
    'invoiceId': inv['id'],
    'kind': kind,
    'amount': Money(amount).toWire(),
    'paymentEventId': null,
    'status': 'open',
    'resolution': null,
    'resolvedBy': null,
    'resolvedAt': null,
    'acknowledgedAmount': null,
    'eventIds': null,
    'acknowledgedEventIds': null,
    'createdAt': _now,
  };

  /// Overpayment (R9): open while overpaid > 0; an acknowledged amount covers the amount up
  /// to `acknowledgedAmount`; growth beyond it zeroes the old row and opens a new conflict.
  void _syncOverpayment(Map<String, dynamic> inv, int overpaid) {
    final id = inv['id'] as String;
    final all = _conflicts(id, 'overpayment').toList();
    final open = all.where((c) => c['status'] == 'open').firstOrNull;
    if (open != null) {
      if (overpaid == 0) {
        _put('money_conflicts', open['id'] as String, {
          ...open,
          'status': 'resolved',
          'resolution': 'cleared',
          'resolvedAt': _now,
        });
      } else {
        _put('money_conflicts', open['id'] as String, {
          ...open,
          'amount': Money(overpaid).toWire(),
        });
      }
      return;
    }
    if (overpaid == 0) return;
    final acked = all.where(
      (c) =>
          c['resolution'] == 'acknowledged' && c['acknowledgedAmount'] != null,
    );
    for (final a in acked) {
      final ackAmount = Money.parse(a['acknowledgedAmount'] as String).piastres;
      if (ackAmount == 0) continue;
      if (overpaid <= ackAmount) {
        if (overpaid < ackAmount) {
          _put('money_conflicts', a['id'] as String, {
            ...a,
            'acknowledgedAmount': Money(overpaid).toWire(),
          });
        }
        return;
      }
      _put('money_conflicts', a['id'] as String, {
        ...a,
        'acknowledgedAmount': '0.00',
      });
    }
    final c = _newConflict(inv, 'overpayment', overpaid);
    _put('money_conflicts', c['id'] as String, c);
  }

  void _syncVoided(Map<String, dynamic> inv) {
    final id = inv['id'] as String;
    final set = _voidedSet(id);
    final open = _conflicts(
      id,
      'voided_payment',
    ).where((c) => c['status'] == 'open').firstOrNull;
    if (set.isEmpty) {
      if (open != null) {
        _put('money_conflicts', open['id'] as String, {
          ...open,
          'status': 'resolved',
          'resolution': 'cleared',
          'resolvedAt': _now,
        });
      }
      return;
    }
    final amount = set.fold<int>(
      0,
      (s, e) => s + Money.parse(e['amount'] as String).piastres,
    );
    final ids = [for (final e in set) e['id'] as String];
    final base = open ?? _newConflict(inv, 'voided_payment', amount);
    _put('money_conflicts', base['id'] as String, {
      ...base,
      'amount': Money(amount).toWire(),
      'eventIds': ids,
    });
  }

  /// `balance = Σ overpaid − Σ counted credit − Σ refunds` (credit spending and refunds are
  /// not modelled, so this is Σ overpaid).
  void _syncCredit(String studentId) {
    var balance = 0;
    for (final i in (_tables['invoices'] ?? const {}).values) {
      if (i['studentId'] == studentId) {
        balance += Money.parse(i['overpaid'] as String).piastres;
      }
    }
    if (balance == 0 && _get('student_credits', studentId) == null) return;
    _put('student_credits', studentId, {
      'studentId': studentId,
      'balance': Money(balance).toWire(),
    });
  }
}
