import 'dart:async';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../core/egypt_defaults.dart';
import '../../core/tenant_clock.dart';
import '../db/tables.dart';
import '../sync/outbox.dart';
import 'profile_repository.dart';

/// A stored feed row, with whether its latest write is unconfirmed.
typedef StoredRow = ({Map<String, dynamic> json, bool pending});

/// One feed table as a repository uses it: read, watched (again after each write of this phone and each pull), and written
/// through the outbox.
class LiveTable {
  LiveTable({
    required this.table,
    required Database db,
    required Outbox outbox,
    ProfileAccess? profile,
    DateTime Function()? now,
    Stream<void>? changes,
  }) : _db = db,
       _outbox = outbox,
       _profile = profile,
       _now = now ?? DateTime.now,
       _external = changes;

  final String table;
  final Database _db;
  final Outbox _outbox;
  final ProfileAccess? _profile;
  final DateTime Function() _now;
  final Stream<void>? _external;
  final _ticks = StreamController<void>.broadcast(sync: true);

  /// Today (`YYYY-MM-DD`) in the tenant's timezone, recomputed on every call.
  Future<String> today() async => (await now()).date;

  /// The day and the minute of it in the tenant's timezone, recomputed on every call.
  Future<({String date, int minute})> now() async {
    var zone = EgyptDefaults.timezone;
    try {
      final row = await _profile?.watch().first;
      if (row != null) zone = row.timezone;
    } on Object {
      // No profile yet: the Egyptian default, never the device's zone.
    }
    final at = _now();
    return (
      date: tenantToday(zone, now: at),
      minute: tenantMinutesOfDay(zone, now: at),
    );
  }

  Future<List<StoredRow>> read({
    String? where,
    List<Object?>? args,
    String orderBy = 'date DESC, id',
  }) async {
    final rows = await _db.query(
      table,
      where: where,
      whereArgs: args,
      orderBy: orderBy,
    );
    final spec = feedTableFor(table)!;
    return [
      for (final r in rows)
        (
          json: <String, dynamic>{'id': r['id'], ...spec.decodeData(r)},
          pending: r[kPendingColumn] == 1,
        ),
    ];
  }

  Stream<T> live<T>(Future<T> Function() read) {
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

  /// Enqueues the command and shows its effect to every watcher.
  Future<void> send(String type, Map<String, dynamic> payload) async {
    await _outbox.enqueue(type, payload);
    _ticks.add(null);
  }
}

/// [v] as the strict server schema wants an id.
String wireId(String v, String name) {
  final l = v.toLowerCase();
  if (!RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  ).hasMatch(l)) {
    throw ArgumentError.value(v, name, 'a uuid');
  }
  return l;
}

/// [v] when it is a real `YYYY-MM-DD`.
String wireDate(String v, [String name = 'date']) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(v)) {
    throw ArgumentError.value(v, name, 'YYYY-MM-DD');
  }
  final p = v.split('-').map(int.parse).toList();
  if (ymd(DateTime.utc(p[0], p[1], p[2])) != v) {
    throw ArgumentError.value(v, name, 'a real date');
  }
  return v;
}

/// [v] trimmed, or null when nothing is left; refused when longer than [max].
String? wireText(String? v, String name, {required int max}) {
  final t = v?.trim() ?? '';
  if (t.length > max) {
    throw ArgumentError.value(v, name, 'at most $max characters');
  }
  return t.isEmpty ? null : t;
}
