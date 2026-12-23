import 'package:mudarris_api/mudarris_api.dart';

import '../../data/repos/students_repository.dart' show normalizeArabic;

/// One student read from a line of a pasted list.
class StudentLine {
  const StudentLine({required this.name, this.phones = const [], this.problem});

  final String name;

  /// Valid Egyptian mobiles, in the order written.
  final List<String> phones;

  /// Why this line cannot be added, in Arabic; null when it can.
  final String? problem;

  bool get ok => problem == null;
}

/// An Egyptian mobile as people write it: with or without +20 or the leading zero (Excel drops it), spaced, dashed or in
/// brackets.
final _mobile = RegExp(
  r'(?<!\d)(?:(?:\+|00)?20[ \-]?)?\(?0?1[0125](?:[ \-()]{0,2}\d){8}(?!\d)',
);

/// Digits left after the mobiles are taken out: a number with a mistake in it.
final _otherNumber = RegExp(r'\+?\d(?:[ \-()]{0,2}\d){4,}');

/// `1- `, `2) `, `3\t`, `4 `: the line's own number.
final _index = RegExp(
  r'^\s*\d{1,3}\s*(?:[-.)،,:/]|\t|\s(?=\p{L}))\s*',
  unicode: true,
);
final _edges = RegExp(r'^[\s\-–—_:،,;|.()]+|[\s\-–—_:،,;|.()]+$');

/// Direction marks that WhatsApp and phones put around numbers; they would hide a number or stick to a name.
final _marks = RegExp('[\u200e\u200f\u061c\u202a-\u202e\u2066-\u2069\ufeff]');

/// Reads a list of students: one to a line, a name with any numbers after or before it, as copied from Excel, a notes app
/// or WhatsApp. Line numbers and a heading line are dropped; a name seen before (in [existing], or higher in the list) is
/// marked, so pasting the same list twice adds nobody twice.
List<StudentLine> parseStudentLines(
  String text, {
  Iterable<String> existing = const [],
}) {
  final seen = {for (final n in existing) normalizeArabic(n)};
  final out = <StudentLine>[];
  final clean = normalizeDigits(
    text,
  ).replaceAll(_marks, '').replaceAll('\u00a0', ' ');
  for (final raw in clean.split(RegExp(r'\r?\n|\r'))) {
    var line = raw.replaceFirst(_index, '');
    if (line.trim().isEmpty) continue;
    final phones = <String>[];
    var badNumber = false;
    line = line.replaceAllMapped(_mobile, (m) {
      final digits = m.group(0)!.replaceAll(RegExp(r'[^\d+]'), '');
      final phone = canonicalPhone(
        RegExp(r'^1[0125]\d{8}$').hasMatch(digits) ? '0$digits' : digits,
      );
      if (phone == null) {
        badNumber = true;
      } else if (!phones.contains(phone)) {
        phones.add(phone);
      }
      return '\t';
    });
    line = line.replaceAllMapped(_otherNumber, (_) {
      badNumber = true;
      return '\t';
    });
    final name = line
        .split(RegExp(r'[\t|;،,]'))
        .map((c) => c.replaceAll(_edges, '').trim())
        .where((c) => c.isNotEmpty)
        .join(' ')
        .replaceAll(RegExp(r'\s+'), ' ');
    if (phones.isEmpty && !badNumber && _isHeading(name)) continue;
    final key = normalizeArabic(name);
    final problem = name.isEmpty
        ? 'مفيش اسم'
        : name.length > 200
        ? 'الاسم طويل جدًا'
        : badNumber
        ? 'رقم غلط'
        : !seen.add(key)
        ? 'موجود قبل كده'
        : null;
    out.add(StudentLine(name: name, phones: phones, problem: problem));
  }
  return out;
}

/// `الاسم  موبايل ولي الأمر`: the first row of a sheet.
bool _isHeading(String line) =>
    line.contains('اسم') &&
    (line.contains('موبايل') ||
        line.contains('تليفون') ||
        line.contains('رقم') ||
        line == 'الاسم' ||
        line == 'اسم الطالب');
