import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../core/canonical_json.dart';
import '../core/instapay.dart';
import '../core/money.dart';
import '../core/phone.dart';
import '../ids/codes.dart';
import '../ids/ids.dart';
import '../sync/command.dart';
import 'fake_api.dart' show fakeErrorCode;
import 'fake_schemas.dart';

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
  'class.log': 'mark_homework',
  'class.plan': 'edit_groups',
  'entity.delete': null,
  // Nobody's permission: only the owner passes.
  'student.erase': 'owner',
  'pending_registration.dismiss': 'edit_students',
  'pending_registration.convert': 'edit_students',
  'payment.record': 'collect_payments',
  'payment.reopen': 'edit_invoices',
  'invoice.create': 'edit_invoices',
  'invoice.cancel': 'edit_invoices',
  'invoice.uncancel': 'edit_invoices',
  'invoice.adjust': 'edit_invoices',
  'invoice.add_extra': 'edit_invoices',
  'invoice.remove_extra': 'edit_invoices',
  'invoice_adjustment.confirm': 'edit_invoices',
  'invoice_adjustment.dismiss': 'edit_invoices',
  'credit.apply': 'edit_invoices',
  'credit.refund': 'edit_invoices',
  'money_conflict.resolve': 'edit_invoices',
  'billing_calendar.set': 'manage_settings',
  'expense.save': 'view_reports',
  'expense.delete': 'view_reports',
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
  'class_days': 'view_groups',
  'pending_registrations': 'view_students',
  'invoices': 'view_invoices',
  'invoice_adjustments': 'view_invoices',
  'billing_calendar': 'view_invoices',
  'payment_events': 'view_payments',
  'student_credits': 'view_payments',
  'money_conflicts': 'view_payments',
  'expenses': 'view_reports',
  'tenant_billing_summary': null,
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

DateTime _lastWeekday(int year, int month, int weekday) {
  var d = DateTime.utc(year, month + 1, 0);
  while (d.weekday != weekday) {
    d = d.subtract(const Duration(days: 1));
  }
  return d;
}

/// The UTC offset of Africa/Cairo at [instant]: +2, or +3 during Egypt's DST, which since
/// 2023 runs from the last Friday of April 00:00 local (Thursday 22:00 UTC) to the end of the
/// last Thursday of October (24:00 local DST = 21:00 UTC). The fake's tenant time zone is
/// always Africa/Cairo (`profile.timezone` is stored but not applied). Limitation: years
/// before 2023 are treated as +2 all year (Egypt's 2014 and pre-2011 DST is not modelled).
Duration fakeCairoOffset(DateTime instant) {
  final t = instant.toUtc();
  if (t.year < 2023) return const Duration(hours: 2);
  final start = _lastWeekday(
    t.year,
    4,
    DateTime.friday,
  ).subtract(const Duration(hours: 2));
  final end = _lastWeekday(
    t.year,
    10,
    DateTime.thursday,
  ).add(const Duration(hours: 21));
  final dst = !t.isBefore(start) && t.isBefore(end);
  return Duration(hours: dst ? 3 : 2);
}

/// The Cairo calendar day of [instant], as a UTC midnight.
DateTime fakeCairoToday(DateTime instant) {
  final l = instant.toUtc().add(fakeCairoOffset(instant));
  return DateTime.utc(l.year, l.month, l.day);
}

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
/// - **Payload validation**: every documented command is checked against a port of its
///   strict zod schema (`fake_schemas.dart`) before the permission check.
/// - **Money ledger** (`apps/api/src/money/**`): `payment.record`, `payment.reopen`,
///   `credit.apply`, `credit.refund`, `invoice.create/cancel/uncancel/adjust`,
///   `invoice_adjustment.confirm/dismiss`, `money_conflict.resolve`, `billing_calendar.set`.
///   `balance = Σ overpaid − Σ counted credit − Σ refunds`; a negative balance is a
///   `credit_overdrawn` conflict (R9 watermark like overpayment).
///
/// Deliberately not modelled (validated, then `applied` with no feed effect): repricing
/// (billing edits and the calendar never touch invoices here), per-session invoices,
/// discounts on new invoices, exam question sets (`exam.set_questions`, `exam.regrade`) and
/// grading (`essay.grade`, `exam_result.record_paper/approve/set_bonus`). Money in advance
/// neither: credit stays until a `credit.apply` here, and money over the sum is always an
/// `overpayment`, while the server spends it by itself and asks only when two people took it.
///
/// Time: the clock is injected (no wall clock); the tenant-local day uses
/// [fakeCairoOffset] (Africa/Cairo with Egypt's DST rule since 2023).
class FakeSyncServer {
  FakeSyncServer({required this.tenantId, required this.clock}) {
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
  ///
  /// Derived money cannot be seeded: `payment_events`, `student_credits` and
  /// `money_conflicts` throw [ArgumentError] (use [seedPayment] or commands), and an invoice
  /// whose `collected`/`overpaid`/`remaining`/`status`/`lastReopenTs` disagree with an empty
  /// event set throws too. A seeded invoice is re-derived from its events at once.
  String seedEntity(String entity, Map<String, dynamic> data) {
    if (const {
      'payment_events',
      'student_credits',
      'money_conflicts',
    }.contains(entity)) {
      throw ArgumentError(
        'seedEntity($entity): derived money state; use seedPayment() or commands',
      );
    }
    final row = _withDefaults(entity, _copy(data));
    final id = _rowId(entity, row);
    if (entity == 'invoices') _checkSeededInvoice(row, data);
    final before = _head;
    _put(entity, id, row);
    if (entity == 'students') _ensureAccessCodes(id);
    if (entity == 'invoices') _recompute(id);
    if (_head != before) onHead?.call(_head);
    return id;
  }

  /// Records a payment exactly like a `payment.record` from the owner (event id = a new
  /// command id, stored like any command result). Returns the event id. Throws
  /// [StateError] if the command would be rejected.
  String seedPayment(
    String studentId,
    String month,
    String amount, {
    DateTime? clientTs,
    String method = 'cash',
  }) {
    final id = newId();
    final ts = (clientTs ?? clock()).toUtc().toIso8601String();
    final before = _head;
    final r = _one(
      {
        'commandId': id,
        'type': 'payment.record',
        'payload': {
          'studentId': studentId,
          'month': month,
          'amount': amount,
          'method': method,
        },
        'clientTs': ts,
      },
      id,
      const FakeActor(userId: _systemActor, role: 'owner', perms: {}),
    );
    if (r['status'] != 'applied') {
      throw StateError('seedPayment rejected: ${r['code']} ${r['message']}');
    }
    if (_head != before) onHead?.call(_head);
    return id;
  }

  static const _systemActor = '00000000-0000-4000-8000-000000000000';

  void _checkSeededInvoice(
    Map<String, dynamic> row,
    Map<String, dynamic> sent,
  ) {
    final net = Money.parse(row['net'] as String).piastres;
    final cancelled = row['status'] == 'cancelled';
    final expected = <String, Object?>{
      'collected': '0.00',
      'overpaid': '0.00',
      'remaining': Money(cancelled ? 0 : net).toWire(),
      'status': cancelled ? 'cancelled' : (net == 0 ? 'paid' : 'pending'),
      'lastReopenTs': null,
    };
    final hasEvents = (_tables['payment_events'] ?? const {}).values.any(
      (e) => e['invoiceId'] == row['id'],
    );
    for (final e in expected.entries) {
      if (!sent.containsKey(e.key) || hasEvents) continue;
      final v = sent[e.key];
      final isMoney = e.key != 'status' && e.value is String;
      final same = isMoney && v is String
          ? Money.tryParseInput(v) != null &&
                Money.tryParseInput(v) == Money.tryParseInput(e.value as String)
          : v == e.value;
      if (!same) {
        throw ArgumentError(
          'seedEntity(invoices): ${e.key}=$v disagrees with an invoice without events '
          '(expected ${e.value}); seed the invoice, then seedPayment()',
        );
      }
    }
  }

  // ---------------------------------------------------------------- reads

  /// The current row, or null (deleted or never written).
  Map<String, dynamic>? row(String entity, String id) {
    final r = _tables[entity]?[id.toLowerCase()];
    return r == null ? null : _copy(r);
  }

  /// What REST changes on the profile (its pictures): the feed carries it like any other change.
  void patchProfile(Map<String, dynamic> fields) => _put(
    'teacher_profiles',
    tenantId,
    {...row('teacher_profiles', tenantId)!, ...fields},
  );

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
      throw FakeHttpError(fail, fakeErrorCode(fail));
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
      throw FakeHttpError(fail, fakeErrorCode(fail));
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
    try {
      kFakeCommandSchemas[type]!(payload, 'payload');
    } on FakeSchemaError catch (e) {
      return store(_rejected(id, 'validation_failed', e.message));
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
    'class.log': _classLog,
    'class.plan': _classPlan,
    'expense.save': _expenseSave,
    'expense.delete': _expenseDelete,
    'entity.delete': _entityDelete,
    'student.erase': _studentErase,
    'pending_registration.dismiss': _registrationDismiss,
    'pending_registration.convert': _registrationConvert,
    'payment.record': _paymentRecord,
    'payment.reopen': _paymentReopen,
    'invoice.create': _invoiceCreate,
    'invoice.cancel': _invoiceCancel,
    'invoice.uncancel': _invoiceUncancel,
    'money_conflict.resolve': _conflictResolve,
    'invoice.adjust': _invoiceAdjust,
    'invoice.add_extra': _addExtra,
    'invoice.remove_extra': _removeExtra,
    'invoice_adjustment.confirm': (c) => _adjustmentDecide(c, confirm: true),
    'invoice_adjustment.dismiss': (c) => _adjustmentDecide(c, confirm: false),
    'credit.apply': _creditApply,
    'credit.refund': _creditRefund,
    'billing_calendar.set': _calendarSet,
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

  /// Tenant-local today (Africa/Cairo, see [fakeCairoOffset]).
  DateTime get _localToday => fakeCairoToday(clock());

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
    'displayName': 'المدرس',
    'honorific': 'ustaz',
    'gender': 'male',
    'subjects': <String>[],
    'gradesTaught': <String>[],
    'timezone': 'Africa/Cairo',
    'currency': 'EGP',
    'contactPhone': null,
    'payWallet': null,
    'payInstapay': null,
    'slogan': null,
    'bio': null,
    'registrationOpen': false,
    'accent': 'green',
    'pageShowSchedule': false,
    'logoVersion': null,
    'coverVersion': null,
    'dailySummaryEnabled': true,
    'dailySummaryHour': 21,
    'quietHoursStart': null,
    'quietHoursEnd': null,
    'feeReminders': false,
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
        'overLimitAt': null,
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
        'sessionsPerPayment': 1,
        'chargeAbsence': false,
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
      'invoice_adjustments' => {
        'kind': 'rules',
        'delta': '0.00',
        'proposedGross': null,
        'proposedDiscount': null,
        'reason': 'rules_changed',
        'note': null,
        'title': null,
        'status': 'proposed',
        'createdBy': null,
        'decidedBy': null,
        'decidedAt': null,
        'createdAt': now,
      },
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
    'paperTotal': null,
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
    'sessionsPerPayment',
    'chargeAbsence',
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
        'maxStudents' =>
          e.value == null ? null : _int(e.value, 'maxStudents', 1, 10000),
        'billingMode' => _enum(e.value, {
          'monthly',
          'per_session',
        }, 'billingMode'),
        'pricePerMonth' || 'pricePerSession' => _money(e.value, e.key),
        'sessionsPerPayment' => _int(e.value, 'sessionsPerPayment', 1, 60),
        'chargeAbsence' => _bool(e.value, 'chargeAbsence'),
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

  // ---------------------------------------------------------------- classes

  _Applied _classLog(_Ctx c) {
    final p = c.payload;
    if (!p.containsKey('topic') && !p.containsKey('homework')) {
      _invalid('topic or homework is required');
    }
    String? text(String k) {
      final v = _strOrNull(p[k], k);
      return (v ?? '').trim().isEmpty ? null : v!.trim();
    }

    return _classWrite(c, 1, {
      for (final k in ['topic', 'homework'])
        if (p.containsKey(k)) k: text(k),
    });
  }

  _Applied _classPlan(_Ctx c) {
    final p = c.payload;
    final plan = p['plan'];
    final timed = plan == 'moved' || plan == 'extra';
    if (timed != (p['newTime'] != null)) _invalid('newTime');
    if ((plan == 'moved') != (p['newDate'] != null)) _invalid('newDate');
    if (!timed && p['durationMinutes'] != null) _invalid('durationMinutes');
    if (plan == null && p['note'] != null) _invalid('note');
    return _classWrite(c, 366, {
      for (final k in ['plan', 'newDate', 'newTime', 'durationMinutes', 'note'])
        k: p[k],
    });
  }

  _Applied _classWrite(_Ctx c, int ahead, Map<String, dynamic> change) {
    final group = _uuid(c.payload['groupId'], 'groupId');
    final date = _date(c.payload['date'], 'date');
    if (_get('groups', group) == null) throw _Reject('not_found');
    if (DateTime.parse(
      '${date}T00:00:00Z',
    ).isAfter(_localToday.add(Duration(days: ahead)))) {
      _invalid('date is too far ahead');
    }
    final id = classDayId(group, date);
    final row = {
      'topic': null,
      'homework': null,
      'plan': null,
      'newDate': null,
      'newTime': null,
      'durationMinutes': null,
      'note': null,
      ...?_get('class_days', id),
      ...change,
      'id': id,
      'groupId': group,
      'date': date,
      'updatedBy': c.actor.userId,
    };
    if (row['topic'] == null &&
        row['homework'] == null &&
        row['plan'] == null) {
      _delete('class_days', id);
    } else {
      _put('class_days', id, row);
    }
    return _Applied(id);
  }

  // ---------------------------------------------------------------- expenses

  _Applied _expenseSave(_Ctx c) {
    final p = c.payload;
    final id = _uuid(p['id'], 'id');
    final note = (_strOrNull(p['note'], 'note') ?? '').trim();
    _put('expenses', id, {
      'createdBy': c.actor.userId,
      ...?_get('expenses', id),
      'id': id,
      'date': _date(p['date'], 'date'),
      'category': p['category'],
      'amount': Money.parse(p['amount'] as String).toWire(),
      'note': note.isEmpty ? null : note,
    });
    return _Applied(id);
  }

  _Applied _expenseDelete(_Ctx c) {
    final id = _uuid(c.payload['id'], 'id');
    _delete('expenses', id);
    return _Applied(id);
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

  // ---------------------------------------------------------------- student.erase

  _Applied _studentErase(_Ctx c) {
    _strict(c.payload, {'id'});
    final id = _uuid(c.payload['id'], 'id');
    final s = _get('students', id) ?? (throw _Reject('not_found'));
    for (final t in ['attendance', 'homework', 'exam_results']) {
      final his = [
        for (final e in (_tables[t] ?? const {}).entries)
          if (e.value['studentId'] == id) e.key,
      ];
      for (final row in his) {
        _delete(t, row);
      }
    }
    _put('students', id, {
      ...s,
      for (final k in [
        'phone',
        'parentName',
        'parentPhone',
        'groupId',
        'familyId',
        'exemptionReason',
        'privateSchedule',
        'notes',
        'joinDate',
      ])
        k: null,
      'name': 'طالب اتمسحت بياناته',
      'cardCode': newId().replaceAll('-', '').substring(0, 8).toUpperCase(),
      'status': 'inactive',
      'deletedAt': s['deletedAt'] ?? _now,
      'updatedAt': _now,
    });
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
    'payWallet',
    'payInstapay',
    'slogan',
    'bio',
    'registrationOpen',
    'accent',
    'pageShowSchedule',
    'dailySummaryEnabled',
    'dailySummaryHour',
    'quietHoursStart',
    'quietHoursEnd',
    'feeReminders',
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
        case 'contactPhone' || 'payWallet':
          next[e.key] = _phone(v, e.key);
        case 'payInstapay':
          next['payInstapay'] = v == null
              ? null
              : canonicalInstapay(v as String) ?? _invalid('payInstapay');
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
  //
  // Ported from apps/api/src/money/** (payment.commands.ts, credit.commands.ts,
  // invoice.commands.ts, adjustment.commands.ts, calendar.commands.ts, ledger.ts and
  // invoice-ledger.service.ts). Rejection order follows each handler.

  /// The calendar percent of [month] (100 when it has no row).
  int _calendarPercent(String month) =>
      (_get('billing_calendar', calendarRowId(month))?['percent'] as int?) ??
      100;

  /// Creates `(studentId, month)` from the student's group price: monthly at the calendar
  /// percent (rounded half-up to a whole pound; 0 % is unbillable), per-session at 0
  /// sessions. A student without a group, or an unbillable month, gets a `0.00` invoice when
  /// [allowUnbillable] (payments are never refused), else null (`not_billable`).
  /// Not modelled: discounts, private fees, half months.
  Map<String, dynamic>? _ensureInvoice(
    String studentId,
    String month,
    String origin, {
    bool allowUnbillable = true,
  }) {
    final id = invoiceId(studentId, month);
    final cur = _get('invoices', id);
    if (cur != null) return cur;
    final s = _get('students', studentId)!;
    final g = _get('groups', s['groupId'] as String?);
    final live = g != null && g['status'] != 'deleted';
    final monthly = !live || g['billingMode'] != 'per_session';
    final percent = _calendarPercent(month);
    var gross = 0;
    if (live && monthly) {
      final price = Money.parse(g['pricePerMonth'] as String).piastres;
      // Half-up to a whole pound (100 piastres).
      gross = ((price * percent + 5000) ~/ 10000) * 100;
    }
    final billable = live && !(monthly && percent == 0);
    if (!billable && !allowUnbillable) return null;
    final row = _withDefaults('invoices', {
      'id': id,
      'studentId': studentId,
      'month': month,
      'groupId': live ? g['id'] : null,
      'mode': monthly ? 'monthly' : 'per_session',
      'sessionCount': monthly ? null : 0,
      'pricing': {
        'mode': monthly ? 'monthly' : 'per_session',
        'groupId': live ? g['id'] : null,
        'unitPrice': !live
            ? '0.00'
            : (monthly ? g['pricePerMonth'] : g['pricePerSession']),
        'calendarPercent': percent,
      },
      'gross': Money(gross).toWire(),
      'net': Money(gross).toWire(),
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
    Map<String, dynamic>? inv,
    String studentId,
    String kind,
  ) => {
    'id': id,
    'studentId': studentId,
    'invoiceId': inv?['id'],
    'month': inv?['month'],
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

  void _eventIdFree(String id) {
    if (_get('payment_events', id) != null) {
      throw _Reject('already_exists', 'a payment event with this id exists');
    }
  }

  _Applied _paymentRecord(_Ctx c) {
    final p = c.payload;
    final studentId = _requireStudent(p['studentId']);
    final month = _monthArg(p['month']);
    final amount = _money(p['amount'], 'amount');
    final method = p['method'] == null
        ? 'cash'
        : _enum(p['method'], _methods, 'method');
    final note = _strOrNull(p['note'], 'note', max: 500);
    _eventIdFree(c.commandId);
    final inv = _ensureInvoice(studentId, month, 'payment')!;
    _put('payment_events', c.commandId, {
      ..._event(c, c.commandId, inv, studentId, 'payment'),
      'amount': amount,
      'method': method,
      'note': note,
    });
    final id = inv['id'] as String;
    _recompute(id);
    return _Applied(id, _invoiceData(id));
  }

  _Applied _paymentReopen(_Ctx c) {
    final p = c.payload;
    final studentId = _requireStudent(p['studentId']);
    final month = _monthArg(p['month']);
    final ids = <String>{
      for (final s in p['seenEventIds'] as List) (s as String).toLowerCase(),
    }.toList();
    _eventIdFree(c.commandId);
    final inv = _ensureInvoice(studentId, month, 'payment')!;
    _put('payment_events', c.commandId, {
      ..._event(c, c.commandId, inv, studentId, 'reopen'),
      'seenCollected': _money(p['seenCollected'], 'seenCollected'),
      'seenEventIds': ids,
    });
    final id = inv['id'] as String;
    _recompute(id);
    return _Applied(id, _invoiceData(id));
  }

  _Applied _invoiceCreate(_Ctx c) {
    final studentId = _requireStudent(c.payload['studentId']);
    final month = _monthArg(c.payload['month']);
    final inv = _ensureInvoice(
      studentId,
      month,
      'manual',
      allowUnbillable: false,
    );
    if (inv == null) {
      throw _Reject(
        'not_billable',
        'This student is not billable for this month',
      );
    }
    return _Applied(inv['id'] as String, _invoiceData(inv['id'] as String));
  }

  /// invoice.commands.ts `existing`: student, month range, then the invoice (not_found).
  Map<String, dynamic> _existingInvoice(Map<String, dynamic> p) {
    final studentId = _requireStudent(p['studentId']);
    final month = _monthArg(p['month']);
    return _get('invoices', invoiceId(studentId, month)) ??
        (throw _Reject('not_found', 'Invoice not found'));
  }

  /// Supersedes the invoice's open proposal (invoice.cancel does).
  void _supersedeProposals(String invoiceId) {
    for (final a in rows('invoice_adjustments')) {
      if (a['invoiceId'] == invoiceId && a['status'] == 'proposed') {
        _put('invoice_adjustments', a['id'] as String, {
          ...a,
          'status': 'superseded',
        });
      }
    }
  }

  _Applied _invoiceCancel(_Ctx c) {
    final inv = _existingInvoice(c.payload);
    final id = inv['id'] as String;
    if (inv['status'] != 'cancelled') {
      if (Money.parse(inv['collected'] as String).piastres > 0) {
        throw _Reject(
          'invoice_has_payments',
          'This invoice has collected money: reopen it first',
        );
      }
      _put('invoices', id, {
        ...inv,
        'status': 'cancelled',
        'cancelReason': 'manual',
        'cancelledAt': _now,
        'remaining': '0.00',
        'updatedAt': _now,
      });
      _supersedeProposals(id);
      _recompute(id);
    }
    return _Applied(id, _invoiceData(id));
  }

  _Applied _invoiceUncancel(_Ctx c) {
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

  /// `net = gross − discount + adjustmentsTotal` (a generated column in the API).
  static String _net(Map<String, dynamic> inv) => Money(
    Money.parse(inv['gross'] as String).piastres -
        Money.parse(inv['discount'] as String).piastres +
        Money.parse(inv['adjustmentsTotal'] as String).piastres,
  ).toWire();

  /// invoice.adjust: `net + delta < 0` is `net_would_be_negative`; adds to
  /// `adjustmentsTotal`, records a confirmed manual `invoice_adjustments` row, recomputes.
  _Applied _invoiceAdjust(_Ctx c) {
    final p = c.payload;
    final inv = _existingInvoice(p);
    final id = inv['id'] as String;
    final delta = Money.parse(p['delta'] as String).piastres;
    if (Money.parse(inv['net'] as String).piastres + delta < 0) {
      throw _Reject(
        'net_would_be_negative',
        'The adjustment would make the invoice net negative',
      );
    }
    _addToTotal(inv, delta);
    _manual(c, newId(), inv, delta, note: (p['reason'] as String).trim());
    _recompute(id);
    return _Applied(id, _invoiceData(id));
  }

  void _addToTotal(Map<String, dynamic> inv, int delta) {
    final next = {
      ...inv,
      'adjustmentsTotal': Money(
        Money.parse(inv['adjustmentsTotal'] as String).piastres + delta,
      ).toWire(),
      'updatedAt': _now,
    };
    next['net'] = _net(next);
    _put('invoices', inv['id'] as String, next);
  }

  void _manual(
    _Ctx c,
    String adjId,
    Map<String, dynamic> inv,
    int delta, {
    String? note,
    String? title,
  }) => _put('invoice_adjustments', adjId, {
    'id': adjId,
    'invoiceId': inv['id'],
    'studentId': inv['studentId'],
    'month': inv['month'],
    'kind': 'manual',
    'delta': Money(delta).toWire(),
    'proposedGross': null,
    'proposedDiscount': null,
    'reason': 'manual',
    'note': note,
    'title': title,
    'status': 'confirmed',
    'createdBy': c.actor.userId,
    'decidedBy': c.actor.userId,
    'decidedAt': _now,
    'createdAt': _now,
  });

  /// extra.commands.ts: a named amount on the month, its row under the command's id. An invoice the server cancelled by itself
  /// comes back with the extra alone; one cancelled by hand does not.
  _Applied _addExtra(_Ctx c) {
    final p = c.payload;
    final studentId = _requireStudent(p['studentId']);
    final month = _monthArg(p['month']);
    var inv = _ensureInvoice(studentId, month, 'manual')!;
    final id = inv['id'] as String;
    if (inv['status'] == 'cancelled') {
      if (inv['cancelReason'] == 'manual') {
        throw _Reject(
          'invoice_cancelled',
          'The invoice of this month is cancelled',
        );
      }
      inv = {
        ...inv,
        'status': 'pending',
        'cancelReason': null,
        'cancelledAt': null,
        'gross': '0.00',
        'discount': '0.00',
      };
    }
    final amount = Money.parse(p['amount'] as String).piastres;
    _addToTotal(inv, amount);
    _manual(c, c.commandId, inv, amount, title: (p['title'] as String).trim());
    _recompute(id);
    return _Applied(id, {..._invoiceData(id), 'extraId': c.commandId});
  }

  _Applied _removeExtra(_Ctx c) {
    final x = _get('invoice_adjustments', c.payload['id'] as String);
    if (x == null || x['title'] == null) {
      throw _Reject('not_found', 'Extra not found');
    }
    final id = x['invoiceId'] as String;
    if (x['status'] != 'dismissed') {
      final inv = _get('invoices', id)!;
      final amount = Money.parse(x['delta'] as String).piastres;
      if (Money.parse(inv['net'] as String).piastres < amount) {
        throw _Reject(
          'net_would_be_negative',
          'Without the extra the invoice net would be negative',
        );
      }
      _addToTotal(inv, -amount);
      _put('invoice_adjustments', x['id'] as String, {
        ...x,
        'status': 'dismissed',
        'decidedBy': c.actor.userId,
        'decidedAt': _now,
      });
      _recompute(id);
    }
    return _Applied(id, _invoiceData(id));
  }

  /// adjustment.commands.ts: only a `proposed` row (else `adjustment_not_open`); confirm
  /// copies the proposed gross/discount (`net_would_be_negative` with the invoice's manual
  /// adjustments; a cancelled invoice is `adjustment_not_open`) and recomputes; dismiss only
  /// marks it. Per-session confirm-time pricing is not modelled.
  _Applied _adjustmentDecide(_Ctx c, {required bool confirm}) {
    final id = _uuid(c.payload['id'], 'id');
    final adj =
        _get('invoice_adjustments', id) ??
        (throw _Reject('not_found', 'Adjustment not found'));
    if (adj['status'] != 'proposed') {
      throw _Reject('adjustment_not_open', 'This adjustment is no longer open');
    }
    final invId = adj['invoiceId'] as String;
    if (confirm) {
      final inv = _get('invoices', invId)!;
      if (inv['status'] == 'cancelled') {
        throw _Reject('adjustment_not_open', 'The invoice is cancelled');
      }
      final next = {
        ...inv,
        'gross': adj['proposedGross'],
        'discount': adj['proposedDiscount'],
        'updatedAt': _now,
      };
      next['net'] = _net(next);
      if (Money.parse(next['net'] as String).isNegative) {
        throw _Reject(
          'net_would_be_negative',
          'Confirming would make the invoice net negative with its manual adjustments',
        );
      }
      _put('invoices', invId, next);
    }
    _put('invoice_adjustments', id, {
      ...adj,
      'status': confirm ? 'confirmed' : 'dismissed',
      'decidedBy': c.actor.userId,
      'decidedAt': _now,
    });
    if (confirm) _recompute(invId);
    return _Applied(id, {'invoiceId': invId, ..._invoiceData(invId)});
  }

  int _balance(String studentId) => Money.parse(
    (_get('student_credits', studentId)?['balance'] as String?) ?? '0.00',
  ).piastres;

  /// credit.apply: student, month, invoice (`not_billable`), then `insufficient_credit`
  /// (amount above the balance), then `exceeds_remaining`; appends a `credit` event
  /// (id = commandId) and recomputes. `counted: false` when it landed before a reopen.
  _Applied _creditApply(_Ctx c) {
    final p = c.payload;
    final studentId = _requireStudent(p['studentId']);
    final month = _monthArg(p['month']);
    final inv = _ensureInvoice(
      studentId,
      month,
      'manual',
      allowUnbillable: false,
    );
    if (inv == null) {
      throw _Reject(
        'not_billable',
        'This student is not billable for this month',
      );
    }
    final id = inv['id'] as String;
    final amount = Money.parse(p['amount'] as String).piastres;
    final balance = _balance(studentId);
    if (amount > balance) {
      throw _Reject(
        'insufficient_credit',
        "The student's credit is ${Money(balance).toWire()}",
      );
    }
    final remaining = Money.parse(_get('invoices', id)!['remaining'] as String);
    if (amount > remaining.piastres) {
      throw _Reject(
        'exceeds_remaining',
        'The invoice has ${remaining.toWire()} remaining',
      );
    }
    _eventIdFree(c.commandId);
    final event = {
      ..._event(c, c.commandId, inv, studentId, 'credit'),
      'amount': Money(amount).toWire(),
    };
    _put('payment_events', c.commandId, event);
    _recompute(id);
    final last = _get('invoices', id)!['lastReopenTs'];
    final counted =
        last == null || !_ts(event['effectiveTs']).isBefore(_ts(last));
    return _Applied(id, {..._invoiceData(id), 'counted': counted});
  }

  /// credit.refund: `insufficient_credit` above the balance; a student-level `refund` event
  /// (no invoice, no month); the balance is re-derived.
  _Applied _creditRefund(_Ctx c) {
    final p = c.payload;
    final studentId = _requireStudent(p['studentId']);
    final amount = Money.parse(p['amount'] as String).piastres;
    final balance = _balance(studentId);
    if (amount > balance) {
      throw _Reject(
        'insufficient_credit',
        "The student's credit is ${Money(balance).toWire()}",
      );
    }
    _eventIdFree(c.commandId);
    _put('payment_events', c.commandId, {
      ..._event(c, c.commandId, null, studentId, 'refund'),
      'amount': Money(amount).toWire(),
      'note': _strOrNull(p['note'], 'note', max: 500),
    });
    final after = _syncCredit(studentId);
    return _Applied(studentId, {'balance': after});
  }

  /// billing_calendar.set: 100 deletes the month's row (feed tombstone); anything else upserts
  /// `{id: calendarRowId(month), month, percent}`. Repricing is not modelled (counts are 0).
  _Applied _calendarSet(_Ctx c) {
    final month = _monthArg(c.payload['month']);
    final percent = (c.payload['percent'] as num).toInt();
    final id = calendarRowId(month);
    if (percent == 100) {
      _delete('billing_calendar', id);
    } else {
      _put('billing_calendar', id, {
        'id': id,
        'month': month,
        'percent': percent,
      });
    }
    return _Applied(id, {
      'percent': percent,
      'repriced': 0,
      'proposed': 0,
      'cancelled': 0,
      'restored': 0,
      'refreshSkipped': false,
    });
  }

  _Applied _conflictResolve(_Ctx c) {
    final id = _uuid(c.payload['id'], 'id');
    final action = c.payload['action'] as String;
    final conflict =
        _get('money_conflicts', id) ??
        (throw _Reject('not_found', 'Conflict not found'));
    if (conflict['status'] != 'open') {
      throw _Reject('conflict_not_open', 'This conflict is already resolved');
    }
    final kind = conflict['kind'] as String;
    if (action == 'restore_payment' && kind != 'voided_payment') {
      _invalid('restore_payment applies to voided_payment conflicts only');
    }
    final invId = conflict['invoiceId'] as String?;
    var resolution = 'acknowledged';
    final restored = <String>[];
    var targets = <String>[];
    if (kind == 'voided_payment') {
      final shown = (conflict['eventIds'] as List?)?.cast<String>();
      targets = [
        for (final e in _voidedSet(invId!))
          if (shown == null || shown.contains(e['id'])) e['id'] as String,
      ];
      if (targets.isEmpty) {
        resolution = 'cleared';
      } else if (action == 'restore_payment') {
        resolution = 'payment_restored';
      }
    }
    if (resolution == 'payment_restored') {
      final inv = _get('invoices', invId!)!;
      final last = inv['lastReopenTs'] == null
          ? null
          : _ts(inv['lastReopenTs']);
      var stamp = clock().toUtc();
      if (last != null && last.isAfter(stamp)) stamp = last;
      for (final eid in targets) {
        final e = _get('payment_events', eid)!;
        final rid = restoreEventId(c.commandId, eid);
        restored.add(rid);
        _put('payment_events', rid, {
          ...e,
          'id': rid,
          'method': 'restore',
          'restoresEventId': eid,
          'note': 'restored $id',
          'seenCollected': null,
          'seenEventIds': null,
          'clientTs': _iso(stamp),
          'effectiveTs': _iso(stamp),
          'receivedAt': _now,
          'actorId': c.actor.userId,
        });
      }
    }
    // Resolve before recomputing: the recompute then sees the acknowledgement (R9 / R13).
    _put('money_conflicts', id, {
      ...conflict,
      'status': 'resolved',
      'resolution': resolution,
      'resolvedBy': c.actor.userId,
      'resolvedAt': _now,
      if (kind == 'voided_payment') ...{
        'acknowledgedEventIds': resolution == 'acknowledged' ? targets : null,
        if (targets.isNotEmpty) 'eventIds': targets,
      } else
        'acknowledgedAmount': conflict['amount'],
    });
    if (invId != null && kind == 'voided_payment') _recompute(invId);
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

  /// invoice-ledger.service.ts `recompute`: re-derives the invoice from its event set (a pure
  /// function of the set), then its conflicts and the student's credit.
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
    _syncAmountConflict(
      'overpayment',
      inv['studentId'] as String,
      id,
      overpaid,
    );
    _syncVoided(inv);
    _syncCredit(inv['studentId'] as String);
  }

  Map<String, dynamic> _newConflict(
    String studentId,
    String? invoiceId,
    String kind,
    int amount,
  ) => {
    'id': newId(),
    'studentId': studentId,
    'invoiceId': invoiceId,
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

  /// invoice-ledger.service.ts `syncConflict` (R9), for `overpayment` (per invoice) and
  /// `credit_overdrawn` (per student): at most one open; a staff-acknowledged amount
  /// (`acknowledgedAmount > 0`) covers the derived amount up to it while nothing is open (a
  /// smaller amount lowers it); growth beyond zeroes it and opens a new conflict; an open
  /// one follows the amount and is resolved `cleared` at 0.
  void _syncAmountConflict(
    String kind,
    String studentId,
    String? invoiceId,
    int amount,
  ) {
    bool mine(Map<String, dynamic> c) =>
        c['kind'] == kind &&
        (kind == 'credit_overdrawn'
            ? c['studentId'] == studentId
            : c['invoiceId'] == invoiceId);
    final all = rows('money_conflicts').where(mine).toList();
    final open = all.where((c) => c['status'] == 'open').firstOrNull;
    if (open == null) {
      final ack = all
          .where(
            (c) =>
                c['acknowledgedAmount'] != null &&
                Money.parse(c['acknowledgedAmount'] as String).piastres > 0,
          )
          .firstOrNull;
      if (ack != null) {
        final watermark = Money.parse(
          ack['acknowledgedAmount'] as String,
        ).piastres;
        if (amount <= watermark) {
          if (amount < watermark) {
            _put('money_conflicts', ack['id'] as String, {
              ...ack,
              'acknowledgedAmount': Money(amount).toWire(),
            });
          }
          return;
        }
        _put('money_conflicts', ack['id'] as String, {
          ...ack,
          'acknowledgedAmount': '0.00',
        });
      }
    }
    if (amount > 0) {
      if (open == null) {
        final c = _newConflict(studentId, invoiceId, kind, amount);
        _put('money_conflicts', c['id'] as String, c);
      } else {
        _put('money_conflicts', open['id'] as String, {
          ...open,
          'amount': Money(amount).toWire(),
        });
      }
    } else if (open != null) {
      _put('money_conflicts', open['id'] as String, {
        ...open,
        'status': 'resolved',
        'resolution': 'cleared',
        'resolvedAt': _now,
      });
    }
  }

  void _syncVoided(Map<String, dynamic> inv) {
    final id = inv['id'] as String;
    final set = _voidedSet(id);
    final open = rows('money_conflicts')
        .where(
          (c) =>
              c['invoiceId'] == id &&
              c['kind'] == 'voided_payment' &&
              c['status'] == 'open',
        )
        .firstOrNull;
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
    final base =
        open ??
        _newConflict(inv['studentId'] as String, id, 'voided_payment', amount);
    _put('money_conflicts', base['id'] as String, {
      ...base,
      'amount': Money(amount).toWire(),
      'eventIds': ids,
    });
  }

  /// invoice-ledger.service.ts `recomputeCredit`:
  /// `balance = Σ invoices.overpaid − Σ counted credit events − Σ refunds` (signed); the row
  /// is written once non-zero; a negative balance is the student's `credit_overdrawn`.
  String _syncCredit(String studentId) {
    var balance = 0;
    final invoices = {
      for (final i in (_tables['invoices'] ?? const {}).values)
        if (i['studentId'] == studentId) i['id']: i,
    };
    for (final i in invoices.values) {
      balance += Money.parse(i['overpaid'] as String).piastres;
    }
    for (final e in (_tables['payment_events'] ?? const {}).values) {
      if (e['studentId'] != studentId) continue;
      if (e['kind'] == 'refund') {
        balance -= Money.parse(e['amount'] as String).piastres;
      } else if (e['kind'] == 'credit') {
        final last = invoices[e['invoiceId']]?['lastReopenTs'];
        if (last == null || !_ts(e['effectiveTs']).isBefore(_ts(last))) {
          balance -= Money.parse(e['amount'] as String).piastres;
        }
      }
    }
    final formatted = Money(balance).toWire();
    if (balance != 0 || _get('student_credits', studentId) != null) {
      _put('student_credits', studentId, {
        'studentId': studentId,
        'balance': formatted,
      });
    }
    _syncAmountConflict(
      'credit_overdrawn',
      studentId,
      null,
      balance < 0 ? -balance : 0,
    );
    return formatted;
  }
}
