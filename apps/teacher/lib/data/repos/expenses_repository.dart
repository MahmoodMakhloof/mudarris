import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../core/tenant_clock.dart';
import '../sync/outbox.dart';
import 'live_table.dart';
import 'profile_repository.dart';

export 'expenses_specs.dart' show expenseSpecs, kExpenses;

/// The longest note the server takes, and how far ahead an expense can be.
const kMaxExpenseNote = 200;
const kMaxExpenseDays = 31;

/// One expense as listed, with whether its latest write is unconfirmed.
class ExpenseEntry {
  const ExpenseEntry(this.row, {required this.pending});

  final ExpenseRow row;
  final bool pending;
}

/// What the expense screens need; widget tests fake it.
abstract interface class ExpensesAccess {
  /// Today (`YYYY-MM-DD`) in the tenant's timezone.
  Future<String> today();

  /// The expenses of a month (`YYYY-MM`), the latest day first.
  Stream<List<ExpenseEntry>> watchMonth(String month);

  /// Writes an expense; a null [id] is a new one.
  Future<void> save({
    String? id,
    required String date,
    required ExpenseCategory category,
    required Money amount,
    String? note,
  });

  Future<void> delete(String id);
}

/// The `expenses` feed table, written through the outbox (`expense.save`, `expense.delete`).
class ExpensesRepository implements ExpensesAccess {
  ExpensesRepository({
    required Database db,
    required Outbox outbox,
    ProfileAccess? profile,
    DateTime Function()? now,
    Stream<void>? changes,
  }) : _rows = LiveTable(
         table: 'expenses',
         db: db,
         outbox: outbox,
         profile: profile,
         now: now,
         changes: changes,
       );

  final LiveTable _rows;

  @override
  Future<String> today() => _rows.today();

  @override
  Stream<List<ExpenseEntry>> watchMonth(String month) => _rows.live(
    () async => [
      for (final r in await _rows.read(
        where: 'date BETWEEN ? AND ?',
        args: ['$month-01', '$month-31'],
        // An id is made in the order of time: the last one written comes first.
        orderBy: 'date DESC, id DESC',
      ))
        ExpenseEntry(ExpenseRow.fromJson(r.json), pending: r.pending),
    ],
  );

  @override
  Future<void> save({
    String? id,
    required String date,
    required ExpenseCategory category,
    required Money amount,
    String? note,
  }) async {
    if (category == ExpenseCategory.unknown) {
      throw ArgumentError.value(category, 'category');
    }
    if (amount.piastres <= 0) {
      throw ArgumentError.value(amount, 'amount', 'more than nothing');
    }
    if (wireDate(date).compareTo(addDays(await today(), kMaxExpenseDays)) > 0) {
      throw ArgumentError.value(date, 'date', 'at most a month ahead');
    }
    await _rows.send('expense.save', {
      'id': id == null ? newId() : wireId(id, 'id'),
      'date': date,
      'category': category.wire,
      'amount': amount.toWire(),
      'note': ?wireText(note, 'note', max: kMaxExpenseNote),
    });
  }

  @override
  Future<void> delete(String id) =>
      _rows.send('expense.delete', {'id': wireId(id, 'id')});
}
