import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/core/pdf_kit.dart';
import 'package:mudarris_teacher/core/teacher_copy.dart';
import 'package:mudarris_teacher/features/cards/card_sheet_pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../support/fake_students.dart';

TeacherCopy copy() => TeacherCopy(
  TeacherProfileRow.fromJson({
    'id': 't1',
    'displayName': 'سامي',
    'honorific': 'mister',
    'gender': 'male',
    'subjects': ['math'],
    'gradesTaught': ['1st_secondary'],
    'timezone': 'Africa/Cairo',
    'currency': 'EGP',
    'contactPhone': null,
    'slogan': null,
    'bio': null,
    'registrationOpen': true,
    'dailySummaryEnabled': false,
    'dailySummaryHour': 20,
    'quietHoursStart': null,
    'quietHoursEnd': null,
    'billing': {
      'mode': 'monthly',
      'billDay': 1,
      'halfMonthThreshold': 15,
      'graceDays': 0,
      'siblingDiscountPercent': '0.00',
      'exemptionReasons': <Object>[],
    },
  }),
);

String cardCodeOf(int i) => 'ABCD${(2000 + i).toString()}';

List<StudentCard> cards(int n, {bool codes = true}) => [
  for (var i = 0; i < n; i++)
    StudentCard(
      name: 'طالب $i',
      groupName: 'مجموعة أ',
      subject: 'رياضيات',
      cardCode: cardCodeOf(i),
      parentCode: codes ? 'PPPP-QQQQ-${(1000 + i)}' : null,
      studentCode: codes ? 'SSSS-TTTT-${(1000 + i)}' : null,
    ),
];

/// The PDF is built uncompressed so its Latin (Courier) text is greppable.
Future<String> sheet(List<StudentCard> c) async =>
    latin1.decode(await buildCardSheet(c, copy(), compress: false));

int pages(String pdf) => RegExp(r'/Type\s*/Page(?!s)').allMatches(pdf).length;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('9 students make 2 pages and every card code is in the text', () async {
    final pdf = await sheet(cards(9));
    expect(pages(pdf), 2);
    for (var i = 0; i < 9; i++) {
      expect(pdf, contains(cardCodeOf(i)));
      expect(pdf, contains('PPPP-QQQQ-${1000 + i}'));
    }
  });

  test('8 students fit on one page, 9 need two', () async {
    expect(pages(await sheet(cards(8))), 1);
    expect(pages(await sheet(cards(9))), 2);
  });

  test('without access codes the PDF holds only the card code', () async {
    final pdf = await sheet(cards(3, codes: false));
    expect(pdf, contains(cardCodeOf(0)));
    expect(pdf, isNot(contains('PPPP-QQQQ')));
    expect(pdf, isNot(contains('SSSS-TTTT')));
  });

  group('loadStudentCards', () {
    final group = GroupRow.fromJson({
      'id': 'g1',
      'name': 'مجموعة أ',
      'subject': 'math',
      'stage': 'secondary',
      'gradeYear': '1st_secondary',
      'schedule': <Object>[],
      'maxStudents': null,
      'billingMode': 'monthly',
      'pricePerMonth': '100.00',
      'pricePerSession': null,
      'isOnline': false,
      'color': null,
      'sortOrder': 0,
      'status': 'active',
      'updatedAt': '2026-12-01T00:00:00.000Z',
    });

    List<StudentRow> students(int n) => [
      for (var i = 0; i < n; i++)
        StudentRow.fromJson(
          studentJson(
            's$i',
            name: 'طالب $i',
            cardCode: cardCodeOf(i),
            groupId: 'g1',
          ),
        ),
    ];

    test('fetches at most 4 at a time', () async {
      final access = _CountingAccess();
      final r = await loadStudentCards(
        students: students(10),
        groups: {'g1': group},
        access: access,
        canManageCodes: true,
      );
      expect(r.cards, hasLength(10));
      expect(r.missing, isEmpty);
      expect(access.peak, 4);
      expect(r.cards.first.parentCode, 'AAAA-BBBB-CCCC');
    });

    test('without manage_access_codes nothing is fetched', () async {
      final access = _CountingAccess();
      final r = await loadStudentCards(
        students: students(3),
        groups: {'g1': group},
        access: access,
        canManageCodes: false,
      );
      expect(access.calls, 0);
      expect(r.cards.every((c) => c.parentCode == null), isTrue);
    });

    test(
      'retry fetches only the missing students and keeps the codes',
      () async {
        final first = _CountingAccess(failFor: {'s1'});
        final r1 = await loadStudentCards(
          students: students(3),
          groups: {'g1': group},
          access: first,
          canManageCodes: true,
        );
        expect(first.calls, 3);
        expect(r1.missing.map((s) => s.id), ['s1']);
        final second = _CountingAccess();
        final r2 = await loadStudentCards(
          students: students(3),
          groups: {'g1': group},
          access: second,
          canManageCodes: true,
          have: r1.codes,
        );
        expect(second.fetched, ['s1']);
        expect(r2.missing, isEmpty);
        expect(r2.cards.map((c) => c.name), ['طالب 0', 'طالب 1', 'طالب 2']);
        expect(r2.cards.every((c) => c.parentCode != null), isTrue);
      },
    );

    test('card QR codes use error correction level M', () {
      final qr = pdfQrBarcode() as dynamic;
      expect(qr.errorCorrectLevel, pw.BarcodeQRCorrectionLevel.medium);
    });

    test('a failed fetch is reported, not printed half-filled', () async {
      final access = _CountingAccess(failFor: {'s1'});
      final r = await loadStudentCards(
        students: students(3),
        groups: {'g1': group},
        access: access,
        canManageCodes: true,
      );
      expect(r.missing.map((s) => s.id), ['s1']);
      expect(r.cards.map((c) => c.name), ['طالب 0', 'طالب 2']);
    });
  });
}

class _CountingAccess extends FakeAccessCodes {
  _CountingAccess({this.failFor = const {}});

  final Set<String> failFor;
  int calls = 0;
  final fetched = <String>[];
  int _live = 0;
  int peak = 0;

  @override
  Future<AccessCodes> codes(String studentId) async {
    calls++;
    fetched.add(studentId);
    _live++;
    if (_live > peak) peak = _live;
    await Future<void>.delayed(const Duration(milliseconds: 5));
    _live--;
    if (failFor.contains(studentId)) throw StateError('offline');
    return super.codes(studentId);
  }
}
