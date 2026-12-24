import 'dart:async';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/repos/expenses_repository.dart';

ExpenseEntry expenseEntry(
  String id,
  String date,
  ExpenseCategory category,
  String amount, {
  String? note,
  bool pending = false,
}) => ExpenseEntry(
  ExpenseRow.fromJson({
    'id': id,
    'date': date,
    'category': category.wire,
    'amount': amount,
    'note': note,
    'createdBy': null,
  }),
  pending: pending,
);

/// An [ExpensesAccess] over an in-memory list; records every call.
class FakeExpensesAccess implements ExpensesAccess {
  FakeExpensesAccess({
    this.todayValue = '2026-12-04',
    List<ExpenseEntry>? initial,
  }) : entries = [...?initial];

  String todayValue;
  List<ExpenseEntry> entries;
  final saved = <ExpenseEntry>[];
  final deleted = <String>[];
  int _n = 0;
  final _changes = StreamController<void>.broadcast(sync: true);

  @override
  Future<String> today() async => todayValue;

  @override
  Stream<List<ExpenseEntry>> watchMonth(String month) async* {
    List<ExpenseEntry> read() => [
      for (final e in entries)
        if (e.row.date.startsWith(month)) e,
    ]..sort((a, b) => b.row.date.compareTo(a.row.date));
    yield read();
    await for (final _ in _changes.stream) {
      yield read();
    }
  }

  @override
  Future<void> save({
    String? id,
    required String date,
    required ExpenseCategory category,
    required Money amount,
    String? note,
  }) async {
    final e = expenseEntry(
      id ?? 'new-${++_n}',
      date,
      category,
      amount.toWire(),
      note: (note ?? '').trim().isEmpty ? null : note!.trim(),
      pending: true,
    );
    saved.add(e);
    entries = [
      for (final x in entries)
        if (x.row.id != e.row.id) x,
      e,
    ];
    _changes.add(null);
  }

  @override
  Future<void> delete(String id) async {
    deleted.add(id);
    entries = [
      for (final e in entries)
        if (e.row.id != id) e,
    ];
    _changes.add(null);
  }
}
