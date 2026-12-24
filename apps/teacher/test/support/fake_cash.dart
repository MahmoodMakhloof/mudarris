import 'dart:async';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/repos/cash_repository.dart';

/// A [CashAccess] over an in-memory list.
class FakeCashAccess implements CashAccess {
  FakeCashAccess({
    this.todayValue = '2026-12-04',
    List<CashEntry>? initial,
    this.kept = const {},
  }) : entries = [...?initial];

  String todayValue;
  List<CashEntry> entries;
  Map<String, String> kept;
  final asked = <(String, String)>[];
  final _changes = StreamController<void>.broadcast(sync: true);

  void add(CashEntry e) {
    entries = [e, ...entries];
    _changes.add(null);
  }

  @override
  Future<String> today() async => todayValue;

  @override
  Stream<List<CashEntry>> watch(String from, String to) async* {
    asked.add((from, to));
    List<CashEntry> read() => [
      for (final e in entries)
        if (e.date.compareTo(from) >= 0 && e.date.compareTo(to) <= 0) e,
    ];
    yield read();
    await for (final _ in _changes.stream) {
      yield read();
    }
  }

  @override
  Future<Map<String, String>> names() async => kept;

  @override
  Future<void> keepNames(Map<String, String> names) async => kept = names;
}

int _n = 0;

CashEntry cashEntry(
  String studentId,
  String date,
  String amount, {
  String? id,
  String time = '17:20',
  PaymentMethod? method = PaymentMethod.cash,
  String? by = 'u1',
  String? month,
  bool back = false,
  bool pending = false,
  String? undoneBy,
}) => CashEntry(
  id: id ?? 'cash-${_n++}',
  date: date,
  time: time,
  studentId: studentId,
  amount: Money.parse(amount),
  method: back ? null : method,
  actorId: pending ? null : by,
  month: back ? null : month ?? date.substring(0, 7),
  back: back,
  pending: pending,
  undone: undoneBy != null,
  undoneBy: undoneBy,
);
