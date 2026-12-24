import 'dart:async';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../db/tables.dart';
import '../sync/outbox.dart';
import 'groups_repository.dart' show scheduleToWire;

export 'students_specs.dart' show studentSpecs;

final _diacritics = RegExp('[ً-ٰٟـ]');

/// Arabic search form: diacritics and tatweel stripped, `أإآ` to `ا`, `ة` to
/// `ه`, `ى` to `ي`, lower-cased, Arabic digits to ASCII.
String normalizeArabic(String s) => normalizeDigits(s)
    .replaceAll(_diacritics, '')
    .replaceAll(RegExp('[أإآ]'), 'ا')
    .replaceAll('ة', 'ه')
    .replaceAll('ى', 'ي')
    .toLowerCase()
    .trim();

/// Whether [s] is who a teacher means by [query]: a part of the name however it is spelled («احمد» finds «أحمد»), or of a
/// phone or the card code. An empty query is everyone.
bool studentMatches(StudentRow s, String query) {
  final q = normalizeArabic(query);
  if (q.isEmpty || normalizeArabic(s.name).contains(q)) return true;
  final digits = normalizeDigits(query).trim();
  return (s.phone ?? '').contains(digits) ||
      (s.parentPhone ?? '').contains(digits) ||
      s.cardCode.contains(query.trim().toUpperCase());
}

/// What `student.create` carries. Phones are raw input: the repository
/// canonicalises them (blank = none = null).
class StudentDraft {
  const StudentDraft({
    required this.name,
    this.phone,
    this.parentName,
    this.parentPhone,
    this.groupId,
    this.notes,
    this.familyId,
    this.joinDate,
    this.isPrivate,
    this.discountType,
    this.discountValue,
    this.discountIsPercent,
    this.exemptionReason,
    this.customMonthlyFee,
    this.privateSchedule,
  });

  final String name;
  final String? phone;
  final String? parentName;
  final String? parentPhone;
  final String? groupId;
  final String? notes;
  final String? familyId;

  /// `YYYY-MM-DD`; the server defaults to today.
  final String? joinDate;
  final bool? isPrivate;

  /// `none`, `sibling`, `free` or `custom` (the server defaults to `none`).
  final String? discountType;

  /// A percent (0..100) when [discountIsPercent], else a fixed amount.
  final Money? discountValue;
  final bool? discountIsPercent;

  /// A key of the profile's exemption reasons; required for `free`.
  final String? exemptionReason;
  final Money? customMonthlyFee;
  final List<ScheduleItem>? privateSchedule;
}

/// A student as listed, with whether its latest write is still unconfirmed.
class StudentEntry {
  const StudentEntry(this.student, {required this.pending});

  final StudentRow student;
  final bool pending;
}

/// What the students screens need; widget tests fake it.
abstract interface class StudentsAccess {
  Stream<List<StudentEntry>> watch({
    String? groupId,
    String query = '',
    StudentStatus? status,
  });
  Stream<StudentEntry?> watchOne(String id);

  /// How many active students each group has, by its id.
  Stream<Map<String, int>> watchCounts();

  /// Enqueues `student.create`; returns the new id.
  Future<String> create(StudentDraft draft);

  /// [exemptionKeys] are the profile's exemption reason keys; when given, a
  /// `free` student must carry one of them.
  Future<void> patch(
    String id,
    Map<String, dynamic> fields, {
    Set<String>? exemptionKeys,
  });
  Future<void> delete(String id);

  /// Deletes him and forgets who he was, here and on the server; his invoices and payments stay without a name. The owner
  /// only. Nothing brings it back.
  Future<void> erase(String id);
  Future<List<StudentRow>> siblings(String familyId);
  Future<void> linkSibling(String a, String b);
}

/// Students: reads the `students` feed table, writes through the outbox
/// (`student.create`, `student.patch`, `entity.delete`, `student.erase`).
class StudentsRepository implements StudentsAccess {
  StudentsRepository({
    required Database db,
    required Outbox outbox,
    Stream<void>? changes,
  }) : _db = db,
       _outbox = outbox,
       _external = changes;

  final Database _db;
  final Outbox _outbox;
  final Stream<void>? _external;
  final _ticks = StreamController<void>.broadcast(sync: true);

  Future<List<StudentEntry>> _read() async {
    final rows = await _db.query('students');
    final spec = feedTableFor('students')!;
    final out = <StudentEntry>[];
    for (final r in rows) {
      final row = StudentRow.fromJson({'id': r['id'], ...spec.decodeData(r)});
      if (row.isDeleted) continue;
      out.add(StudentEntry(row, pending: r[kPendingColumn] == 1));
    }
    out.sort((a, b) => a.student.name.compareTo(b.student.name));
    return out;
  }

  Stream<T> _live<T>(Future<T> Function() read) {
    late StreamController<T> out;
    StreamSubscription<void>? own;
    StreamSubscription<void>? ext;
    Future<void> emit() async {
      try {
        final v = await read();
        if (!out.isClosed) out.add(v);
      } on Object catch (e) {
        if (!out.isClosed) out.addError(e);
      }
    }

    out = StreamController<T>(
      onListen: () {
        own = _ticks.stream.listen((_) => emit());
        ext = _external?.listen((_) => emit());
        emit();
      },
      onCancel: () async {
        await own?.cancel();
        await ext?.cancel();
      },
    );
    return out.stream;
  }

  @override
  Stream<Map<String, int>> watchCounts() => _live(() async {
    final rows = await _db.rawQuery(
      'SELECT group_id, COUNT(*) AS n FROM students '
      "WHERE status = 'active' AND deleted_at IS NULL AND group_id IS NOT NULL GROUP BY group_id",
    );
    return {for (final r in rows) r['group_id']! as String: r['n']! as int};
  });

  @override
  Stream<List<StudentEntry>> watch({
    String? groupId,
    String query = '',
    StudentStatus? status,
  }) => _live(
    () async => [
      for (final e in await _read())
        if ((groupId == null || e.student.groupId == groupId) &&
            (status == null || e.student.status == status) &&
            studentMatches(e.student, query))
          e,
    ],
  );

  @override
  Stream<StudentEntry?> watchOne(String id) => _live(() async {
    for (final e in await _read()) {
      if (e.student.id == id) return e;
    }
    return null;
  });

  @override
  Future<String> create(StudentDraft d) async {
    final payload = createPayload(d);
    await _outbox.enqueue('student.create', payload);
    _ticks.add(null);
    return payload['id']! as String;
  }

  /// The strict `student.create` payload for [d] (also the `student` of a
  /// `pending_registration.convert`), with a fresh id and card code. Throws
  /// [ArgumentError] for anything the server's schema or merged-state rules
  /// would refuse; nothing is queued here.
  static Map<String, dynamic> createPayload(StudentDraft d) {
    final id = newId();
    final payload = <String, dynamic>{
      'id': id,
      'cardCode': newCardCode(),
      'name': _name(d.name),
      'phone': _phone(d.phone, 'phone'),
      'parentPhone': _phone(d.parentPhone, 'parentPhone'),
      if (d.parentName != null)
        'parentName': _text(d.parentName, 'parentName', 200),
      if (d.groupId != null) 'groupId': _uuid(d.groupId, 'groupId'),
      if (d.notes != null) 'notes': _text(d.notes, 'notes', 2000),
      if (d.familyId != null) 'familyId': _uuid(d.familyId, 'familyId'),
      if (d.joinDate != null) 'joinDate': _date(d.joinDate),
      if (d.isPrivate != null) 'isPrivate': d.isPrivate,
      if (d.discountType != null)
        'discountType': _oneOf(d.discountType, 'discountType', _discountTypes),
      if (d.discountValue != null)
        'discountValue': _money(d.discountValue!, 'discountValue'),
      if (d.discountIsPercent != null) 'discountIsPercent': d.discountIsPercent,
      if (d.exemptionReason != null)
        'exemptionReason': _text(d.exemptionReason, 'exemptionReason', 100),
      if (d.customMonthlyFee != null)
        'customMonthlyFee': _money(d.customMonthlyFee!, 'customMonthlyFee'),
      if (d.privateSchedule != null)
        'privateSchedule': scheduleToWire(d.privateSchedule!),
    };
    // The server's rules on the merged state (defaults: none, 0, percent, no reason).
    _checkDiscountRules(
      type: (payload['discountType'] as String?) ?? 'none',
      value: d.discountValue ?? Money.zero,
      isPercent: (payload['discountIsPercent'] as bool?) ?? true,
      reason: payload['exemptionReason'] as String?,
      keys: null,
    );
    return payload;
  }

  /// Enqueues `student.patch`. [fields] takes the contract keys; [Money] values
  /// are converted to their wire form. Throws [ArgumentError] for anything the
  /// strict schema refuses.
  @override
  Future<void> patch(
    String id,
    Map<String, dynamic> fields, {
    Set<String>? exemptionKeys,
  }) async {
    if (fields.isEmpty) {
      throw ArgumentError.value(fields, 'fields', 'at least one field');
    }
    final clean = <String, dynamic>{};
    for (final e in fields.entries) {
      final v = e.value;
      clean[e.key] = switch (e.key) {
        'name' => _name(v),
        'phone' => _phone(v as String?, 'phone'),
        'parentPhone' => _phone(v as String?, 'parentPhone'),
        'parentName' => v == null ? null : _text(v, 'parentName', 200),
        'notes' => v == null ? null : _text(v, 'notes', 2000),
        'groupId' => v == null ? null : _uuid(v, 'groupId'),
        'familyId' => v == null ? null : _uuid(v, 'familyId'),
        'joinDate' => _date(v),
        'isPrivate' => _bool(v, 'isPrivate'),
        'discountIsPercent' => _bool(v, 'discountIsPercent'),
        'status' => _oneOf(v, 'status', const [
          'active',
          'inactive',
          'suspended',
        ]),
        'discountType' => _oneOf(v, 'discountType', _discountTypes),
        'exemptionReason' =>
          v == null ? null : _text(v, 'exemptionReason', 100),
        'discountValue' => _money(v as Money, 'discountValue'),
        'privateSchedule' =>
          v == null ? null : scheduleToWire(v as List<ScheduleItem>),
        'customMonthlyFee' =>
          v == null ? null : _money(v as Money, 'customMonthlyFee'),
        _ => throw ArgumentError.value(
          e.key,
          'fields',
          'not a student.patch field',
        ),
      };
    }
    await _checkMergedMoneyRules(id, fields, exemptionKeys);
    await _outbox.enqueue('student.patch', {'id': id, 'fields': clean});
    _ticks.add(null);
  }

  static const _discountTypes = ['none', 'sibling', 'free', 'custom'];

  /// The student rules of `students.service.ts` (`validate`) on the state the
  /// patch produces: the stored row plus [fields]. A student the phone does not
  /// have is judged on the fields alone (the server decides the rest).
  Future<void> _checkMergedMoneyRules(
    String id,
    Map<String, dynamic> fields,
    Set<String>? keys,
  ) async {
    const money = {
      'discountType',
      'discountValue',
      'discountIsPercent',
      'exemptionReason',
    };
    if (!fields.keys.any(money.contains)) return;
    StudentRow? cur;
    for (final e in await _read()) {
      if (e.student.id == id) cur = e.student;
    }
    _checkDiscountRules(
      type:
          (fields['discountType'] as String?) ??
          cur?.discountType.wire ??
          'none',
      value: fields.containsKey('discountValue')
          ? fields['discountValue'] as Money
          : cur?.discountValue ?? Money.zero,
      isPercent: fields.containsKey('discountIsPercent')
          ? fields['discountIsPercent'] as bool
          : cur?.discountIsPercent ?? true,
      reason: fields.containsKey('exemptionReason')
          ? fields['exemptionReason'] as String?
          : cur?.exemptionReason,
      keys: keys,
    );
  }

  /// `discountValue` is at most 100 when it is a percent; a `free` student has a
  /// known exemption reason ([keys] is the profile's list, when the caller has it).
  static void _checkDiscountRules({
    required String type,
    required Money value,
    required bool isPercent,
    required String? reason,
    required Set<String>? keys,
  }) {
    if (isPercent && value.piastres > 10000) {
      throw ArgumentError.value(value, 'discountValue', 'at most 100 percent');
    }
    if (type == 'free') {
      final r = (reason ?? '').trim();
      if (r.isEmpty || (keys != null && !keys.contains(r))) {
        throw ArgumentError.value(
          reason,
          'exemptionReason',
          'a known exemption reason for a free student',
        );
      }
    }
  }

  @override
  Future<void> delete(String id) async {
    await _outbox.enqueue('entity.delete', {'entity': 'student', 'id': id});
    _ticks.add(null);
  }

  @override
  Future<void> erase(String id) async {
    await _outbox.enqueue('student.erase', {'id': id});
    _ticks.add(null);
  }

  @override
  Future<List<StudentRow>> siblings(String familyId) async => [
    for (final e in await _read())
      if (e.student.familyId == familyId) e.student,
  ];

  /// Puts [a] and [b], and everyone already in either family, in one family:
  /// [a]'s `familyId`, else [b]'s, else a new uuid. Only the students whose
  /// family changes are patched (`familyId` is a free uuid on the server, so any
  /// student may be re-pointed); [b] is patched last.
  @override
  Future<void> linkSibling(String a, String b) async {
    final all = [for (final e in await _read()) e.student];
    final first = all.where((s) => s.id == a).firstOrNull;
    final second = all.where((s) => s.id == b).firstOrNull;
    if (first == null || second == null || a == b) {
      throw ArgumentError('both students must exist and differ');
    }
    final family = first.familyId ?? second.familyId ?? newId();
    bool inBoth(StudentRow s) =>
        s.id == a ||
        s.id == b ||
        (s.familyId != null &&
            (s.familyId == first.familyId || s.familyId == second.familyId));
    final move = [
      for (final s in all)
        if (inBoth(s) && s.id != b && s.familyId != family) s,
      if (second.familyId != family) second,
    ];
    for (final s in move) {
      await patch(s.id, {'familyId': family});
    }
  }

  // Client-side mirror of `student.commands.ts`.

  static String _name(Object? v) => _text(v, 'name', 200, required: true);

  static String _text(
    Object? v,
    String name,
    int max, {
    bool required = false,
  }) {
    final s = (v as String? ?? '').trim();
    if ((required && s.isEmpty) || s.length > max) {
      throw ArgumentError.value(
        v,
        name,
        '${required ? 1 : 0}..$max characters',
      );
    }
    return s;
  }

  /// Canonical `01XXXXXXXXX`; null or blank is `null` (never `""`); anything
  /// else that is not an Egyptian mobile is refused.
  static String? _phone(String? raw, String name) {
    if (raw == null || raw.trim().isEmpty) return null;
    final c = canonicalPhone(raw);
    if (c == null) {
      throw ArgumentError.value(raw, name, 'an Egyptian mobile number');
    }
    return c;
  }

  static String _uuid(Object? v, String name) {
    if (v is! String ||
        !RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
        ).hasMatch(v)) {
      throw ArgumentError.value(v, name, 'a lowercase uuid');
    }
    return v;
  }

  static String _date(Object? v) {
    if (v is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(v)) {
      throw ArgumentError.value(v, 'joinDate', 'YYYY-MM-DD');
    }
    final d = DateTime.tryParse(v);
    if (d == null || d.toIso8601String().substring(0, 10) != v) {
      throw ArgumentError.value(v, 'joinDate', 'a real date');
    }
    return v;
  }

  static bool _bool(Object? v, String name) {
    if (v is! bool) throw ArgumentError.value(v, name, 'a boolean');
    return v;
  }

  static String _oneOf(Object? v, String name, List<String> allowed) {
    if (!allowed.contains(v)) throw ArgumentError.value(v, name, '$allowed');
    return v! as String;
  }

  static String _money(Money m, String name) {
    if (m.isNegative || m.piastres > 99999999999) {
      throw ArgumentError.value(m, name, 'a non-negative amount');
    }
    return m.toWire();
  }
}
