import 'dart:async';
import 'dart:convert';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../core/egypt_defaults.dart';
import '../../core/tenant_clock.dart';
import '../db/tables.dart';
import 'profile_repository.dart';

/// Money that came into the teacher's hands on a day, or went back out of them.
class CashEntry {
  const CashEntry({
    required this.id,
    required this.date,
    required this.time,
    required this.studentId,
    required this.amount,
    this.method,
    this.actorId,
    this.month,
    this.back = false,
    this.pending = false,
    this.undone = false,
    this.undoneBy,
  });

  final String id;

  /// `YYYY-MM-DD` and `HH:MM` in the tenant's timezone: when it was taken, not which month it pays for.
  final String date;
  final String time;
  final String studentId;

  /// Always more than nothing; [back] says which way it went.
  final Money amount;

  /// Null for what was given back.
  final PaymentMethod? method;

  /// Who took it; null while it waits on this phone (then it is whoever is signed in).
  final String? actorId;

  /// The month it pays for.
  final String? month;

  /// A credit given back to the family.
  final bool back;
  final bool pending;

  /// Written, then undone: no money of the drawer, but the teacher sees it and who did it. [undoneBy] is null while that
  /// waits on this phone.
  final bool undone;
  final String? undoneBy;
}

/// What the cash pages need; widget tests fake it.
abstract interface class CashAccess {
  /// Today (`YYYY-MM-DD`) in the tenant's timezone.
  Future<String> today();

  /// What was taken and given back from [from] to [to] (days, both included), the latest first, and what was undone since,
  /// marked so.
  Stream<List<CashEntry>> watch(String from, String to);

  /// The names of the people who take money, as last heard from the server.
  Future<Map<String, String>> names();
  Future<void> keepNames(Map<String, String> names);
}

/// Reads the `payment_events` of this phone, its own unsent payments included: the drawer is counted without the net.
class CashRepository implements CashAccess {
  CashRepository({
    required Database db,
    ProfileAccess? profile,
    DateTime Function()? now,
    Stream<void>? changes,
  }) : _db = db,
       _profile = profile,
       _now = now ?? DateTime.now,
       _changes = changes;

  final Database _db;
  final ProfileAccess? _profile;
  final DateTime Function() _now;
  final Stream<void>? _changes;

  static const _namesKey = 'staff_names';

  Future<String> _zone() async {
    try {
      final row = await _profile?.watch().first;
      if (row != null) return row.timezone;
    } on Object {
      // No profile yet: the Egyptian default, never the device's zone.
    }
    return EgyptDefaults.timezone;
  }

  @override
  Future<String> today() async => tenantToday(await _zone(), now: _now());

  Future<List<CashEntry>> _read(String from, String to) async {
    final zone = await _zone();
    // The stored times are of several offsets: a day more on each side, then the day itself decides.
    final rows = await _db.rawQuery(
      'SELECT e.id, e.data, e.$kPendingColumn AS waiting, '
      "json_extract(i.data, '\$.lastReopenTs') AS undone, "
      "(SELECT json_extract(o.data, '\$.actorId') FROM payment_events o "
      "WHERE o.invoice_id = e.invoice_id AND o.kind = 'reopen' "
      'ORDER BY o.effective_ts DESC LIMIT 1) AS undone_by '
      'FROM payment_events e LEFT JOIN invoices i ON i.id = e.invoice_id '
      "WHERE e.kind IN ('payment', 'refund') "
      'AND e.effective_ts >= ? AND e.effective_ts < ? '
      'ORDER BY e.effective_ts DESC, e.id DESC',
      [addDays(from, -1), addDays(to, 2)],
    );
    final again = await _restored();
    final out = <CashEntry>[];
    for (final r in rows) {
      final d = (jsonDecode(r['data']! as String) as Map)
          .cast<String, dynamic>();
      final id = r['id']! as String;
      final amount = Money.parse(d['amount']! as String);
      final method = d['method'] == null
          ? null
          : PaymentMethod.decode(d['method']);
      // Puts back one that was undone by mistake: no money moved then.
      if (method == PaymentMethod.restore || amount.piastres <= 0) continue;
      final at = d['effectiveTs']! as String;
      final waiting = r['waiting'] == 1;
      final undone =
          !waiting &&
          !again.contains(id) &&
          _isUndone(at, r['undone'] as String?);
      final local = tenantWallClock(zone, DateTime.parse(at).toUtc());
      final date = ymd(local);
      if (date.compareTo(from) < 0 || date.compareTo(to) > 0) continue;
      final back = d['kind'] == 'refund';
      out.add(
        CashEntry(
          id: id,
          date: date,
          time:
              '${'${local.hour}'.padLeft(2, '0')}:'
              '${'${local.minute}'.padLeft(2, '0')}',
          studentId: d['studentId']! as String,
          amount: amount,
          method: back ? null : method ?? PaymentMethod.cash,
          actorId: waiting ? null : d['actorId'] as String?,
          month: d['month'] as String?,
          back: back,
          pending: waiting,
          undone: undone,
          undoneBy: undone ? r['undone_by'] as String? : null,
        ),
      );
    }
    return out;
  }

  /// Taken before its invoice was last opened again: it pays nothing any more.
  static bool _isUndone(String at, String? undone) =>
      undone != null &&
      DateTime.parse(at).toUtc().isBefore(DateTime.parse(undone).toUtc());

  /// The payments a later `restore` counts again: through the ones between, when a restored one was undone and put back too.
  Future<Set<String>> _restored() async {
    final rows = await _db.rawQuery(
      "SELECT e.id, json_extract(e.data, '\$.restoresEventId') AS of, "
      'e.effective_ts AS at, '
      "json_extract(i.data, '\$.lastReopenTs') AS undone "
      'FROM payment_events e LEFT JOIN invoices i ON i.id = e.invoice_id '
      "WHERE e.kind = 'payment' "
      "AND json_extract(e.data, '\$.restoresEventId') IS NOT NULL",
    );
    final of = {for (final r in rows) r['id']! as String: r['of']! as String};
    final out = <String>{};
    for (final r in rows) {
      if (_isUndone(r['at']! as String, r['undone'] as String?)) continue;
      String? next = of[r['id']];
      while (next != null && out.add(next)) {
        next = of[next];
      }
    }
    return out;
  }

  @override
  Stream<List<CashEntry>> watch(String from, String to) {
    late StreamController<List<CashEntry>> out;
    StreamSubscription<void>? sub;
    Future<void> emit() async {
      try {
        final v = await _read(from, to);
        if (!out.isClosed) out.add(v);
      } on Object catch (e) {
        if (!out.isClosed) out.addError(e);
      }
    }

    out = StreamController<List<CashEntry>>(
      onListen: () {
        sub = _changes?.listen((_) => emit());
        emit();
      },
      onCancel: () => sub?.cancel(),
    );
    return out.stream;
  }

  @override
  Future<Map<String, String>> names() async {
    final rows = await _db.query(
      LocalTables.localPrefs,
      where: 'key = ?',
      whereArgs: [_namesKey],
    );
    if (rows.isEmpty) return const {};
    try {
      return (jsonDecode(rows.first['value']! as String) as Map)
          .cast<String, String>();
    } on Object {
      return const {};
    }
  }

  @override
  Future<void> keepNames(Map<String, String> names) => _db.insert(
    LocalTables.localPrefs,
    {'key': _namesKey, 'value': jsonEncode(names)},
    conflictAlgorithm: ConflictAlgorithm.replace,
  );
}
