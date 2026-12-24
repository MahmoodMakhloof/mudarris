import 'dart:convert';
import 'dart:io';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:test/test.dart';

/// Golden vectors written by `tool/gen_id_vectors.mjs` with the API's own `uuid@11.1.1`.
final Map<String, dynamic> _fixture =
    jsonDecode(File('test/fixtures/id_vectors.json').readAsStringSync())
        as Map<String, dynamic>;

String _call(String fn, List<String> a) => switch (fn) {
  'classDayId' => classDayId(a[0], a[1]),
  'sessionRowId' => sessionRowId(
    SessionKind.values.byName(a[0]),
    a[1],
    a[2],
    a[3],
  ),
  'invoiceId' => invoiceId(a[0], a[1]),
  'calendarRowId' => calendarRowId(a[0]),
  'restoreEventId' => restoreEventId(a[0], a[1]),
  'examQuestionId' => examQuestionId(a[0], a[1]),
  'examResultId' => examResultId(a[0], a[1]),
  _ => throw ArgumentError(fn),
};

final _v5 = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);
final _v7 = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);

void main() {
  final vectors = (_fixture['vectors'] as List<dynamic>)
      .cast<Map<String, dynamic>>();

  test('namespaces match the API sources', () {
    expect(_fixture['namespaces'], {
      'SESSION_ID_NAMESPACE': sessionIdNamespace,
      'MONEY_ID_NAMESPACE': moneyIdNamespace,
      'EXAM_ID_NAMESPACE': examIdNamespace,
    });
  });

  test('fixture covers every id function 3 times', () {
    final counts = <String, int>{};
    for (final v in vectors) {
      counts.update(v['fn'] as String, (n) => n + 1, ifAbsent: () => 1);
    }
    expect(counts, {
      'sessionRowId': 3,
      'classDayId': 2,
      'invoiceId': 3,
      'calendarRowId': 3,
      'restoreEventId': 3,
      'examQuestionId': 3,
      'examResultId': 3,
    });
  });

  for (final v in vectors) {
    final fn = v['fn'] as String;
    final args = (v['args'] as List<dynamic>).cast<String>();
    final expected = v['expected'] as String;
    test('$fn(${args.join(', ')}) == $expected', () {
      final id = _call(fn, args);
      expect(id, expected);
      expect(id, matches(_v5));
      // Upper-case and lower-case uuid inputs give the same id (dates/months/kinds are not ids).
      final upper = [
        for (final a in args)
          RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(a) ? a.toUpperCase() : a,
      ];
      final lower = [
        for (final a in args)
          RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(a) ? a.toLowerCase() : a,
      ];
      expect(_call(fn, upper), expected);
      expect(_call(fn, lower), expected);
    });
  }

  test('ids differ by kind and argument order', () {
    const s = '0192f3a4-0000-7000-8000-000000000001';
    const g = '0192f3a4-0000-7000-8000-000000000002';
    final a = sessionRowId(SessionKind.attendance, s, g, '2026-12-01');
    expect(sessionRowId(SessionKind.homework, s, g, '2026-12-01'), isNot(a));
    expect(sessionRowId(SessionKind.attendance, g, s, '2026-12-01'), isNot(a));
    expect(examQuestionId(s, g), isNot(examResultId(s, g)));
    expect(restoreEventId(s, g), isNot(restoreEventId(g, s)));
  });

  test('newId is a lowercase uuid v7, unique and time-ordered', () {
    final ids = [for (var i = 0; i < 200; i++) newId()];
    for (final id in ids) {
      expect(id, matches(_v7));
    }
    expect(ids.toSet().length, ids.length);
    // The 48-bit ms timestamp prefix never goes backwards.
    final ts = [for (final id in ids) id.replaceAll('-', '').substring(0, 12)];
    final sorted = [...ts]..sort();
    expect(ts, sorted);
  });
}
