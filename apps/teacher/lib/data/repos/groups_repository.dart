import 'dart:async';

import 'package:flutter/painting.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_kit/mudarris_kit.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../core/egypt_defaults.dart';
import '../db/tables.dart';
import '../sync/outbox.dart';

export 'groups_specs.dart' show groupSpecs;

/// A schedule in its wire form (`group.*` and `student.*` share the contract).
/// Throws [ArgumentError] for what the strict schema refuses.
List<Map<String, Object?>> scheduleToWire(List<ScheduleItem> items) =>
    GroupsRepository._schedule(items);

/// The 7 day keys of a schedule item, in the week order of the contract.
const kScheduleDays = [
  'saturday',
  'sunday',
  'monday',
  'tuesday',
  'wednesday',
  'thursday',
  'friday',
];

const _opaque = 0xFF000000;

/// `#RRGGBB` (uppercase) of [c]; never an ARGB int on the wire.
String colorToHex(Color c) {
  final rgb = c.toARGB32() & 0xFFFFFF;
  return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
}

/// The colour of a `#RRGGBB` string; null when it is not one.
Color? hexToColor(String? hex) {
  if (hex == null || !RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(hex)) return null;
  return Color(int.parse(hex.substring(1), radix: 16) | _opaque);
}

/// The group colour palette: every accent but green, which means a state.
final List<String> kGroupPalette = [
  for (final a in groupAccents) colorToHex(a.color),
];

/// The first palette colour no group in [used] has, so a new group stands
/// apart without the teacher choosing.
String nextGroupColor(Iterable<GroupRow> used) {
  final taken = {
    for (final g in used)
      if (g.status == GroupStatus.active)
        colorToHex(groupAccent(g.color, g.id).color),
  };
  return kGroupPalette.firstWhere(
    (h) => !taken.contains(h),
    orElse: () => kGroupPalette[used.length % kGroupPalette.length],
  );
}

/// What `group.create` carries (the contract fields); optional ones are left out
/// of the payload when null.
class GroupDraft {
  const GroupDraft({
    required this.name,
    required this.subject,
    required this.stage,
    required this.gradeYear,
    this.schedule,
    this.maxStudents,
    this.billingMode,
    this.pricePerMonth,
    this.pricePerSession,
    this.sessionsPerPayment,
    this.chargeAbsence,
    this.isOnline,
    this.color,
    this.sortOrder,
  });

  final String name;
  final String subject;
  final String stage;
  final String gradeYear;
  final List<ScheduleItem>? schedule;
  final int? maxStudents;
  final String? billingMode;
  final Money? pricePerMonth;
  final Money? pricePerSession;

  /// By the class: how many are paid at once, and whether a missed one is billed.
  final int? sessionsPerPayment;
  final bool? chargeAbsence;
  final bool? isOnline;

  /// `#RRGGBB` uppercase, or null for none.
  final String? color;
  final int? sortOrder;
}

/// A group as listed, with whether its latest write is still unconfirmed.
class GroupEntry {
  const GroupEntry(this.group, {required this.pending});

  final GroupRow group;
  final bool pending;
}

/// What the groups screens need; widget tests fake it.
abstract interface class GroupsAccess {
  Stream<List<GroupEntry>> watchAll();

  /// Enqueues `group.create`; returns the new id.
  Future<String> create(GroupDraft draft);
  Future<void> patch(String id, Map<String, dynamic> fields);
  Future<void> delete(String id);
}

/// Groups: reads the `groups` feed table, writes through the outbox
/// (`group.create`, `group.patch`, `entity.delete`).
class GroupsRepository implements GroupsAccess {
  GroupsRepository({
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

  Future<List<GroupEntry>> _read() async {
    final rows = await _db.query('groups', orderBy: 'sort_order, id');
    final spec = feedTableFor('groups')!;
    final out = <GroupEntry>[];
    for (final r in rows) {
      final row = GroupRow.fromJson({'id': r['id'], ...spec.decodeData(r)});
      // A deleted group is hidden; archived ones (feed only) stay, read-only.
      if (row.status == GroupStatus.deleted) continue;
      out.add(GroupEntry(row, pending: r[kPendingColumn] == 1));
    }
    out.sort((a, b) {
      final c = a.group.sortOrder.compareTo(b.group.sortOrder);
      return c != 0 ? c : a.group.name.compareTo(b.group.name);
    });
    return out;
  }

  /// The live groups, then again after every change (own write or feed page).
  @override
  Stream<List<GroupEntry>> watchAll() {
    late StreamController<List<GroupEntry>> out;
    StreamSubscription<void>? own;
    StreamSubscription<void>? ext;
    Future<void> emit() async {
      final l = await _read();
      if (!out.isClosed) out.add(l);
    }

    out = StreamController<List<GroupEntry>>(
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
  Future<String> create(GroupDraft d) async {
    final id = newId();
    final payload = <String, dynamic>{
      'id': id,
      'name': _name(d.name),
      'subject': _subject(d.subject),
      'stage': _stage(d.stage),
      'gradeYear': _gradeYear(d.gradeYear, d.stage),
      if (d.schedule != null) 'schedule': _schedule(d.schedule!),
      if (d.maxStudents != null) 'maxStudents': _maxStudents(d.maxStudents),
      if (d.billingMode != null) 'billingMode': _billingMode(d.billingMode),
      if (d.pricePerMonth != null)
        'pricePerMonth': _money(d.pricePerMonth!, 'pricePerMonth'),
      if (d.pricePerSession != null)
        'pricePerSession': _money(d.pricePerSession!, 'pricePerSession'),
      if (d.sessionsPerPayment != null)
        'sessionsPerPayment': _sessionsPerPayment(d.sessionsPerPayment),
      if (d.chargeAbsence != null) 'chargeAbsence': d.chargeAbsence,
      if (d.isOnline != null) 'isOnline': d.isOnline,
      if (d.color != null) 'color': _color(d.color),
      if (d.sortOrder != null) 'sortOrder': _sortOrder(d.sortOrder),
    };
    await _outbox.enqueue('group.create', payload);
    _ticks.add(null);
    return id;
  }

  /// Enqueues `group.patch`. [fields] takes the contract keys; [Money] values and
  /// [ScheduleItem] lists are converted to their wire form. Throws [ArgumentError]
  /// for anything the strict schema refuses (including a stage/grade mismatch,
  /// checked against the stored group).
  @override
  Future<void> patch(String id, Map<String, dynamic> fields) async {
    if (fields.isEmpty) {
      throw ArgumentError.value(fields, 'fields', 'at least one field');
    }
    final clean = <String, dynamic>{};
    for (final e in fields.entries) {
      clean[e.key] = switch (e.key) {
        'name' => _name(e.value),
        'subject' => _subject(e.value),
        'stage' => _stage(e.value),
        'gradeYear' => _gradeKey(e.value),
        'schedule' => _schedule(e.value as List<ScheduleItem>),
        'maxStudents' => e.value == null ? null : _maxStudents(e.value),
        'billingMode' => _billingMode(e.value),
        'pricePerMonth' => _money(e.value as Money, 'pricePerMonth'),
        'pricePerSession' => _money(e.value as Money, 'pricePerSession'),
        'sessionsPerPayment' => _sessionsPerPayment(e.value),
        'chargeAbsence' => _bool(e.value, 'chargeAbsence'),
        'isOnline' => _bool(e.value, 'isOnline'),
        'color' => _color(e.value),
        'sortOrder' => _sortOrder(e.value),
        _ => throw ArgumentError.value(
          e.key,
          'fields',
          'not a group.patch field',
        ),
      };
    }
    if (clean.containsKey('stage') || clean.containsKey('gradeYear')) {
      final cur = (await _read()).where((g) => g.group.id == id);
      final stage =
          clean['stage'] ?? (cur.isEmpty ? null : cur.first.group.stage.wire);
      final grade =
          clean['gradeYear'] ??
          (cur.isEmpty ? null : cur.first.group.gradeYear);
      if (stage != null && grade != null) {
        _gradeYear(grade as String, stage as String);
      }
    }
    await _outbox.enqueue('group.patch', {'id': id, 'fields': clean});
    _ticks.add(null);
  }

  @override
  Future<void> delete(String id) async {
    await _outbox.enqueue('entity.delete', {'entity': 'group', 'id': id});
    _ticks.add(null);
  }

  // Client-side mirror of `group.commands.ts`.

  static String _name(Object? v) => _text(v, 'name', 200);
  static String _subject(Object? v) => _text(v, 'subject', 100);

  static String _text(Object? v, String name, int max) {
    final s = (v as String? ?? '').trim();
    if (s.isEmpty || s.length > max) {
      throw ArgumentError.value(v, name, '1..$max characters');
    }
    return s;
  }

  static String _stage(Object? v) {
    if (!EgyptDefaults.stages.contains(v)) {
      throw ArgumentError.value(v, 'stage', 'unknown stage');
    }
    return v! as String;
  }

  static String _gradeKey(Object? v) {
    if (!EgyptDefaults.grades.containsKey(v)) {
      throw ArgumentError.value(v, 'gradeYear', 'unknown grade');
    }
    return v! as String;
  }

  static String _gradeYear(String grade, String stage) {
    _gradeKey(grade);
    if (!grade.endsWith('_$stage')) {
      throw ArgumentError.value(grade, 'gradeYear', 'does not belong to stage');
    }
    return grade;
  }

  static int _maxStudents(Object? v) {
    if (v is! int || v < 1 || v > 10000) {
      throw ArgumentError.value(v, 'maxStudents', '1..10000');
    }
    return v;
  }

  static int _sessionsPerPayment(Object? v) {
    if (v is! int || v < 1 || v > 60) {
      throw ArgumentError.value(v, 'sessionsPerPayment', '1..60');
    }
    return v;
  }

  static int _sortOrder(Object? v) {
    if (v is! int || v < 0 || v > 100000) {
      throw ArgumentError.value(v, 'sortOrder', '0..100000');
    }
    return v;
  }

  static String _billingMode(Object? v) {
    if (v != 'monthly' && v != 'per_session') {
      throw ArgumentError.value(v, 'billingMode', 'monthly or per_session');
    }
    return v! as String;
  }

  static bool _bool(Object? v, String name) {
    if (v is! bool) throw ArgumentError.value(v, name, 'a boolean');
    return v;
  }

  static String _money(Money m, String name) {
    if (m.isNegative || m.piastres > 99999999999) {
      throw ArgumentError.value(m, name, 'a non-negative amount');
    }
    return m.toWire();
  }

  static String? _color(Object? v) {
    if (v == null) return null;
    if (v is! String || !RegExp(r'^#[0-9A-F]{6}$').hasMatch(v)) {
      throw ArgumentError.value(v, 'color', '#RRGGBB uppercase');
    }
    return v;
  }

  static List<Map<String, Object?>> _schedule(List<ScheduleItem> items) {
    if (items.length > 14) {
      throw ArgumentError.value(items.length, 'schedule', 'at most 14 items');
    }
    return [
      for (final i in items)
        () {
          if (!kScheduleDays.contains(i.day)) {
            throw ArgumentError.value(i.day, 'schedule.day', 'unknown day');
          }
          if (!RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch(i.time)) {
            throw ArgumentError.value(i.time, 'schedule.time', 'HH:MM');
          }
          if (i.durationMinutes < 15 || i.durationMinutes > 480) {
            throw ArgumentError.value(
              i.durationMinutes,
              'schedule.durationMinutes',
              '15..480',
            );
          }
          final loc = i.location?.trim();
          if (loc != null && loc.length > 100) {
            throw ArgumentError.value(loc, 'schedule.location', 'at most 100');
          }
          return {
            'day': i.day,
            'time': i.time,
            'durationMinutes': i.durationMinutes,
            if (loc != null && loc.isNotEmpty) 'location': loc,
          };
        }(),
    ];
  }
}
