import 'dart:collection';
import 'dart:convert';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:test/test.dart';

import '../support/doc_json.dart';

typedef Decoder = Object Function(String scope, Map<String, dynamic> json);

final decoders = <String, Decoder>{
  'GET /family/me': (_, j) => FamilyMe.fromJson(j),
  'GET /family/teacher': (_, j) => TeacherBrand.fromJson(j),
  'GET /family/student': (_, j) => FamilyStudent.fromJson(j),
  'GET /family/home': (s, j) =>
      s == 'parent' ? ParentHome.fromJson(j) : StudentHome.fromJson(j),
  'GET /family/attendance': (_, j) => AttendanceMonth.fromJson(j),
  'GET /family/homework': (_, j) => HomeworkMonth.fromJson(j),
  'GET /family/classes': (_, j) => ClassesMonth.fromJson(j),
  'GET /family/money': (_, j) => MoneyView.fromJson(j),
  'GET /family/exams': (_, j) => ExamList.fromJson(j),
  'GET /family/exams/:examId': (_, j) => ExamDetail.fromJson(j),
  'POST /family/redeem': (_, j) => RedeemResult.fromJson(j),
  'GET /family/notifications': (_, j) => NotificationPage.fromJson(j),
  'GET /family/notification-preferences': (_, j) =>
      NotificationPrefs.fromJson(j),
  'PUT /family/notification-preferences': (_, j) =>
      NotificationPrefs.fromJson(j),
  'GET /family/exam-lan/credentials': (_, j) => LanCredentials.fromJson(j),
  'GET /family/invite-link': (_, j) => InviteLink.fromJson(j),
  'GET /family/consent': (_, j) => j['consent'] == null
      ? 'nobody is asked'
      : ConsentAsk.fromJson((j['consent'] as Map).cast()),
  'POST /family/consent': (_, j) => ConsentState.fromJson(j),
};

class Example {
  Example(this.route, this.scope, this.json);
  final String route;
  final String scope;
  final Map<String, dynamic> json;
}

/// Every ```json block after a `Response (parent|student):` line, per route section.
List<Example> examples() {
  final out = <Example>[];
  final sections = readDoc(
    'FAMILY_API.md',
  ).split(RegExp(r'^## ', multiLine: true));
  final head = RegExp(r'^(GET|POST|PUT|DELETE) (/family/\S+)');
  for (final s in sections) {
    final m = head.firstMatch(s);
    if (m == null) continue;
    final route = '${m.group(1)} ${m.group(2)}';
    final re = RegExp(
      r'Response \((parent|student)\):\s*```json\n(.*?)```',
      dotAll: true,
    );
    for (final r in re.allMatches(s)) {
      out.add(
        Example(route, r.group(1)!, (jsonDecode(r.group(2)!) as Map).cast()),
      );
    }
  }
  return out;
}

Object? mapOptional(Object? v, {required bool drop}) {
  if (v is Map) {
    return {
      for (final e in v.entries)
        if (!(drop && e.value == '<optional>'))
          e.key: e.value == '<optional>'
              ? null
              : mapOptional(e.value, drop: drop),
    };
  }
  if (v is List) return [for (final x in v) mapOptional(x, drop: drop)];
  return v;
}

/// A map that records every key path a decoder reads (`[]` marks list elements).
class Tracking extends MapBase<String, dynamic> {
  Tracking(this._m, this.path, this.read);
  final Map<String, dynamic> _m;
  final String path;
  final Set<String> read;

  static Object? wrap(Object? v, String path, Set<String> read) {
    if (v is Map) {
      return Tracking(v.cast<String, dynamic>(), path, read);
    }
    if (v is List) return [for (final x in v) wrap(x, '$path[]', read)];
    return v;
  }

  @override
  dynamic operator [](Object? key) {
    if (key is! String || !_m.containsKey(key)) return null;
    read.add('$path.$key');
    return wrap(_m[key], '$path.$key', read);
  }

  @override
  void operator []=(String key, dynamic value) => _m[key] = value;
  @override
  void clear() => _m.clear();
  @override
  Iterable<String> get keys => _m.keys;
  @override
  dynamic remove(Object? key) => _m.remove(key);
}

Set<String> allPaths(Object? v, String path) => {
  if (v is Map)
    for (final e in v.entries) ...{
      '$path.${e.key}',
      ...allPaths(e.value, '$path.${e.key}'),
    },
  if (v is List)
    for (final x in v) ...allPaths(x, '$path[]'),
};

/// Keys a model intentionally does not read, per route. Each needs a reason.
const ignoredKeys = <String, Set<String>>{
  // (none today: every documented key is modelled)
};

void main() {
  final all = examples();

  test('every documented key is read by its model', () {
    for (final e in all) {
      final json = (mapOptional(e.json, drop: false) as Map)
          .cast<String, dynamic>();
      final read = <String>{};
      decoders[e.route]!(e.scope, Tracking(json, '', read));
      final missed = allPaths(json, '')
          .difference(read)
          .difference(ignoredKeys['${e.route} ${e.scope}'] ?? const {})
          .toList();
      // A key under an object that was null in the example cannot be reached.
      expect(
        missed,
        isEmpty,
        reason: '${e.route} (${e.scope}) ignores $missed',
      );
    }
  });

  test('the doc yields examples for every response route', () {
    expect(all.map((e) => e.route).toSet().length, greaterThanOrEqualTo(14));
  });

  test('every route with a Response block has a decoder', () {
    for (final r in all.map((e) => e.route).toSet()) {
      expect(decoders.containsKey(r), isTrue, reason: 'no decoder for $r');
    }
    // 204 routes have no Response block and no decoder.
    for (final r in const [
      'POST /family/notifications/seen',
      'PUT /family/push-token',
      'DELETE /family/push-token',
    ]) {
      expect(all.any((e) => e.route == r), isFalse);
    }
  });

  for (final drop in [false, true]) {
    test(
      'every example decodes (<optional> as ${drop ? 'absent key' : 'null'})',
      () {
        for (final e in all) {
          final json = (mapOptional(e.json, drop: drop) as Map)
              .cast<String, dynamic>();
          expect(
            () => decoders[e.route]!(e.scope, json),
            returnsNormally,
            reason: '${e.route} (${e.scope})',
          );
        }
      },
    );
  }

  test(
    'student-scope examples carry no amount key, and decode without money',
    () {
      const amountKeys = {
        'amount',
        'gross',
        'discount',
        'adjustmentsTotal',
        'net',
        'collected',
        'paid',
        'remaining',
        'overpaid',
        'balance',
        'creditBalance',
        'outstanding',
        'outstandingTotal',
        'price',
        'pricePerMonth',
        'pricePerSession',
        'customMonthlyFee',
        'fee',
      };
      bool hasAmount(Object? v) => switch (v) {
        Map() => v.keys.any(amountKeys.contains) || v.values.any(hasAmount),
        List() => v.any(hasAmount),
        _ => false,
      };
      for (final e in all.where((e) => e.scope == 'student')) {
        expect(hasAmount(e.json), isFalse, reason: e.route);
      }
    },
  );

  test(
    'home: the parent body into StudentHome, and the student body into ParentHome, throw',
    () {
      final parent = all.firstWhere(
        (e) => e.route == 'GET /family/home' && e.scope == 'parent',
      );
      final student = all.firstWhere(
        (e) => e.route == 'GET /family/home' && e.scope == 'student',
      );
      expect(() => StudentHome.fromJson(parent.json), throwsFormatException);
      expect(() => ParentHome.fromJson(student.json), throwsFormatException);
    },
  );

  test('decoded values keep money exact and marks as strings', () {
    final home = all.firstWhere(
      (e) => e.route == 'GET /family/home' && e.scope == 'parent',
    );
    final h = ParentHome.fromJson(home.json);
    expect(h.money.currentInvoice!.remaining, const Money(15000));
    expect(h.money.lastPayment!.method, FamilyPaymentMethod.instapay);
    expect(h.latestExam!.score, Marks.parse('17.00'));
    expect(h.latestExam!.percent, 85);
    final exams = all.firstWhere((e) => e.route == 'GET /family/exams');
    expect(ExamList.fromJson(exams.json).trend.single.percent, 85);
  });
}
