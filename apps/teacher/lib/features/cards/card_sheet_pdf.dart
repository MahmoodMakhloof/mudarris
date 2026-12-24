import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show FontWeight;
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/pdf_kit.dart';
import '../../core/teacher_copy.dart';
import '../../core/text_stamps.dart';
import '../../data/repos/access_codes_repository.dart';

/// Cards per A4 portrait sheet: 2 columns by 4 rows of 85 x 54 mm.
const kCardsPerPage = 8;

/// One printable card. The family codes are null when the printer may not see
/// them (no `manage_access_codes`); then only the card QR is printed.
class StudentCard {
  const StudentCard({
    required this.name,
    required this.groupName,
    required this.subject,
    required this.cardCode,
    this.parentCode,
    this.studentCode,
  });

  final String name;
  final String groupName;
  final String subject;

  /// The 8-char card code (attendance and the LAN exam).
  final String cardCode;

  /// Formatted `XXXX-XXXX-XXXX`; secrets, never logged.
  final String? parentCode;
  final String? studentCode;

  bool get hasFamilyCodes => parentCode != null && studentCode != null;
}

/// The cards that could be built, and the students whose family codes could not
/// be fetched (those are not printed half-filled).
class CardLoad {
  const CardLoad(this.cards, this.missing, {this.codes = const {}});

  final List<StudentCard> cards;
  final List<StudentRow> missing;

  /// The family codes fetched so far, by student id; a retry passes them back
  /// as `have` so only [missing] is fetched again.
  final Map<String, AccessCodes> codes;
}

/// Builds the cards for [students]. With [canManageCodes] the family access
/// codes are fetched online, [concurrency] requests at a time; a student whose
/// fetch fails (or answers a malformed code) lands in [CardLoad.missing] and gets
/// no card. Without it nothing is fetched and only the card QR is printed.
Future<CardLoad> loadStudentCards({
  required List<StudentRow> students,
  required Map<String, GroupRow> groups,
  required AccessCodesAccess access,
  required bool canManageCodes,
  int concurrency = 4,
  Map<String, AccessCodes> have = const {},
}) async {
  final codes = <String, AccessCodes>{...have};
  final failed = <String>{};
  final todo = [
    for (final s in students)
      if (!codes.containsKey(s.id)) s,
  ];
  if (canManageCodes && todo.isNotEmpty) {
    var next = 0;
    Future<void> worker() async {
      while (next < todo.length) {
        final s = todo[next++];
        try {
          final c = await access.codes(s.id);
          if (normalizeAccessCode(c.parent) == null ||
              normalizeAccessCode(c.student) == null) {
            throw const FormatException('malformed access code');
          }
          codes[s.id] = c;
        } on Object {
          failed.add(s.id);
        }
      }
    }

    await Future.wait([
      for (var i = 0; i < math.min(concurrency, todo.length); i++) worker(),
    ]);
  }
  return CardLoad(
    [
      for (final s in students)
        if (!failed.contains(s.id))
          StudentCard(
            name: s.name,
            groupName: groups[s.groupId]?.name ?? '',
            subject: groups[s.groupId]?.subject ?? '',
            cardCode: s.cardCode,
            parentCode: codes[s.id]?.parent,
            studentCode: codes[s.id]?.student,
          ),
    ],
    [
      for (final s in students)
        if (failed.contains(s.id)) s,
    ],
    codes: codes,
  );
}

/// An A4 portrait sheet of [cards], [kCardsPerPage] to a page, as PDF bytes: the teacher's own colour and [logo] on top, as
/// in the family app the card opens. Names are stamps, the codes are Latin in Courier, and the QR codes are drawn as shapes.
/// [compress] only exists so tests can read the Latin text out of the bytes.
Future<Uint8List> buildCardSheet(
  List<StudentCard> cards,
  TeacherCopy copy, {
  MdAccent accent = MdAccent.green,
  Uint8List? logo,
  TextStamps? stamps,
  @visibleForTesting bool compress = true,
}) async {
  if (cards.isEmpty) throw ArgumentError('no cards to print');
  final t = stamps ?? TextStamps();
  final look = _Look(
    band: pdfColor(accent.color),
    logo: logo == null ? null : pw.MemoryImage(logo),
    title: await t.text(
      copy.titleWithName,
      size: 10,
      weight: FontWeight.w700,
      height: 1.2,
      color: accent.on,
      maxLines: 1,
      clear: true,
    ),
    parent: await t.text('تطبيق العائلة: ولي الأمر', size: 6, height: 1.2),
    student: await t.text('الطالب', size: 6, height: 1.2),
  );
  final doc = pw.Document(compress: compress);
  for (var start = 0; start < cards.length; start += kCardsPerPage) {
    final chunk = [
      for (final c in cards.skip(start).take(kCardsPerPage))
        await _card(c, look, t, accent),
    ];
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.symmetric(
          horizontal: 12 * pdfMm,
          vertical: 10 * pdfMm,
        ),
        build: (_) => pw.Column(
          children: [
            for (var row = 0; row < kCardsPerPage ~/ 2; row++) ...[
              if (row > 0) pw.SizedBox(height: 5 * pdfMm),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.center,
                children: [
                  for (var col = 0; col < 2; col++) ...[
                    if (col > 0) pw.SizedBox(width: 6 * pdfMm),
                    pw.SizedBox(
                      width: 85 * pdfMm,
                      height: 54 * pdfMm,
                      child: chunk.elementAtOrNull(row * 2 + col),
                    ),
                  ],
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
  return doc.save();
}

/// What every card of a sheet has the same.
class _Look {
  const _Look({
    required this.band,
    required this.logo,
    required this.title,
    required this.parent,
    required this.student,
  });

  final PdfColor band;
  final pw.ImageProvider? logo;
  final Stamp title;
  final Stamp parent;
  final Stamp student;
}

/// The widest a line may be, a little inside the card's edges. A long name is written smaller before it is cut.
const _line = 79 * pdfMm;
const _longest = _line * 1.6;

Future<pw.Widget> _card(
  StudentCard c,
  _Look look,
  TextStamps t,
  MdAccent accent,
) async {
  final ink = pdfColor(MdPalette.ink);
  final muted = pdfColor(MdPalette.muted);
  final subject = c.subject.isEmpty
      ? null
      : await t.text(
          c.subject,
          size: 7.5,
          height: 1.2,
          color: accent.on,
          maxLines: 1,
          clear: true,
        );
  final name = await t.text(
    c.name,
    size: 11.5,
    weight: FontWeight.w700,
    height: 1.2,
    maxWidth: _longest,
    maxLines: 1,
  );
  final group = c.groupName.isEmpty
      ? null
      : await t.text(
          c.groupName,
          size: 8,
          height: 1.2,
          color: MdPalette.muted,
          maxWidth: _longest,
          maxLines: 1,
        );

  final parent = c.parentCode == null
      ? null
      : normalizeAccessCode(c.parentCode!);
  final student = c.studentCode == null
      ? null
      : normalizeAccessCode(c.studentCode!);
  final family = parent != null && student != null;

  pw.Widget qrColumn(
    String data,
    String codeText, {
    Stamp? caption,
    double size = 18,
  }) => pw.Column(
    mainAxisSize: pw.MainAxisSize.min,
    children: [
      pdfQr(data, size, ink),
      pw.SizedBox(height: 0.8 * pdfMm),
      ?caption?.at(),
      pw.Text(
        codeText,
        style: pw.TextStyle(
          font: pw.Font.courier(),
          fontSize: 5.5,
          color: muted,
        ),
      ),
    ],
  );

  return pw.Container(
    decoration: pw.BoxDecoration(
      color: pdfColor(MdPalette.paper),
      border: pw.Border.all(color: pdfColor(MdPalette.line), width: 0.6),
      borderRadius: pw.BorderRadius.circular(2.5 * pdfMm),
    ),
    child: pw.ClipRRect(
      horizontalRadius: 2.5 * pdfMm,
      verticalRadius: 2.5 * pdfMm,
      child: pw.Column(
        children: [
          pw.Container(
            width: 85 * pdfMm,
            height: 11 * pdfMm,
            color: look.band,
            padding: const pw.EdgeInsets.symmetric(horizontal: 2 * pdfMm),
            child: pw.Row(
              children: [
                // As wide as the logo, so the name stays in the middle.
                if (look.logo != null) pw.SizedBox(width: 8.4 * pdfMm),
                pw.Expanded(
                  child: pw.Column(
                    mainAxisAlignment: pw.MainAxisAlignment.center,
                    children: [
                      look.title.at(62 * pdfMm),
                      ?subject?.at(62 * pdfMm),
                    ],
                  ),
                ),
                if (look.logo case final logo?)
                  pw.ClipRRect(
                    horizontalRadius: 1.8 * pdfMm,
                    verticalRadius: 1.8 * pdfMm,
                    child: pw.Image(
                      logo,
                      width: 8.4 * pdfMm,
                      height: 8.4 * pdfMm,
                    ),
                  ),
              ],
            ),
          ),
          pw.SizedBox(height: 1.5 * pdfMm),
          name.at(_line),
          ?group?.at(_line),
          pw.SizedBox(height: 1.5 * pdfMm),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceEvenly,
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              qrColumn(c.cardCode, c.cardCode, size: family ? 18 : 22),
              if (family) ...[
                qrColumn(
                  accessCodeQrPayload(parent),
                  formatAccessCode(parent),
                  caption: look.parent,
                ),
                qrColumn(
                  accessCodeQrPayload(student),
                  formatAccessCode(student),
                  caption: look.student,
                ),
              ],
            ],
          ),
        ],
      ),
    ),
  );
}
