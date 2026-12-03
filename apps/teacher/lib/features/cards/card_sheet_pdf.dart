import 'dart:math' as math;
import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show ByteData, rootBundle;
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/teacher_copy.dart';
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

PdfColor _pdfColor(Color c) => PdfColor.fromInt(c.toARGB32());

const _fontDir = 'packages/mudarris_design/fonts/';

/// An A4 portrait sheet of [cards], [kCardsPerPage] to a page, as PDF bytes.
///
/// Arabic text uses the bundled El Messiri and IBM Plex Sans Arabic, right to
/// left; the codes are Latin in Courier. QR codes are drawn as vectors.
/// [compress] only exists so tests can read the Latin text out of the bytes.
Future<Uint8List> buildCardSheet(
  List<StudentCard> cards,
  TeacherCopy copy, {
  @visibleForTesting bool compress = true,
  @visibleForTesting Future<ByteData> Function(String key)? loadAsset,
}) async {
  if (cards.isEmpty) throw ArgumentError('no cards to print');
  final load = loadAsset ?? rootBundle.load;
  final fonts = _Fonts(
    title: pw.Font.ttf(await load('${_fontDir}ElMessiri-Bold.ttf')),
    body: pw.Font.ttf(await load('${_fontDir}IBMPlexSansArabic-Regular.ttf')),
    bold: pw.Font.ttf(await load('${_fontDir}IBMPlexSansArabic-Bold.ttf')),
    mono: pw.Font.courier(),
  );
  final doc = pw.Document(compress: compress);
  for (var start = 0; start < cards.length; start += kCardsPerPage) {
    final chunk = cards.sublist(
      start,
      math.min(start + kCardsPerPage, cards.length),
    );
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.symmetric(
          horizontal: 12 * PdfPageFormat.mm,
          vertical: 10 * PdfPageFormat.mm,
        ),
        build: (_) => pw.Column(
          children: [
            for (var row = 0; row < kCardsPerPage ~/ 2; row++) ...[
              if (row > 0) pw.SizedBox(height: 5 * PdfPageFormat.mm),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.center,
                children: [
                  for (var col = 0; col < 2; col++) ...[
                    if (col > 0) pw.SizedBox(width: 6 * PdfPageFormat.mm),
                    _cell(
                      row * 2 + col < chunk.length
                          ? chunk[row * 2 + col]
                          : null,
                      fonts,
                      copy,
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

class _Fonts {
  const _Fonts({
    required this.title,
    required this.body,
    required this.bold,
    required this.mono,
  });

  final pw.Font title;
  final pw.Font body;
  final pw.Font bold;
  final pw.Font mono;
}

const _mm = PdfPageFormat.mm;

pw.Widget _cell(StudentCard? c, _Fonts f, TeacherCopy copy) => pw.SizedBox(
  width: 85 * _mm,
  height: 54 * _mm,
  child: c == null ? null : _card(c, f, copy),
);

pw.Widget _arabic(String text, pw.Font font, double size, PdfColor color) =>
    pw.Text(
      text,
      textDirection: pw.TextDirection.rtl,
      textAlign: pw.TextAlign.center,
      style: pw.TextStyle(font: font, fontSize: size, color: color),
    );

/// Error correction M: a smudged print still scans.
@visibleForTesting
pw.Barcode cardQrBarcode() =>
    pw.Barcode.qrCode(errorCorrectLevel: pw.BarcodeQRCorrectionLevel.medium);

pw.Widget _qr(String data, double size, PdfColor ink) => pw.BarcodeWidget(
  barcode: cardQrBarcode(),
  data: data,
  width: size * _mm,
  height: size * _mm,
  color: ink,
  drawText: false,
);

pw.Widget _code(String text, _Fonts f, double size, PdfColor ink) => pw.Text(
  text,
  style: pw.TextStyle(font: f.mono, fontSize: size, color: ink),
);

pw.Widget _card(StudentCard c, _Fonts f, TeacherCopy copy) {
  final onyx = _pdfColor(MdPalette.onyx);
  final ivory = _pdfColor(MdPalette.ivory);
  final champagne = _pdfColor(MdPalette.champagne);
  final paper = _pdfColor(MdPalette.paper);
  final hairline = _pdfColor(MdPalette.hairline);
  final muted = _pdfColor(MdPalette.muted);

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
    String? caption,
    double size = 18,
  }) => pw.Column(
    mainAxisSize: pw.MainAxisSize.min,
    children: [
      _qr(data, size, onyx),
      pw.SizedBox(height: 0.8 * _mm),
      if (caption != null) _arabic(caption, f.body, 5.5, onyx),
      _code(codeText, f, 5.5, muted),
    ],
  );

  return pw.Container(
    decoration: pw.BoxDecoration(
      color: paper,
      border: pw.Border.all(color: hairline, width: 0.6),
      borderRadius: pw.BorderRadius.circular(2.5 * _mm),
    ),
    child: pw.ClipRRect(
      horizontalRadius: 2.5 * _mm,
      verticalRadius: 2.5 * _mm,
      child: pw.Column(
        children: [
          pw.Container(
            width: 85 * _mm,
            height: 11 * _mm,
            color: onyx,
            padding: const pw.EdgeInsets.symmetric(horizontal: 3 * _mm),
            child: pw.Column(
              mainAxisAlignment: pw.MainAxisAlignment.center,
              children: [
                _arabic(copy.titleWithName, f.title, 9, champagne),
                if (c.subject.isNotEmpty) _arabic(c.subject, f.body, 7, ivory),
              ],
            ),
          ),
          pw.SizedBox(height: 1.5 * _mm),
          _arabic(c.name, f.bold, 10, onyx),
          if (c.groupName.isNotEmpty) _arabic(c.groupName, f.body, 7.5, muted),
          pw.SizedBox(height: 1.5 * _mm),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceEvenly,
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              qrColumn(c.cardCode, c.cardCode, size: family ? 18 : 22),
              if (family) ...[
                qrColumn(
                  accessCodeQrPayload(parent),
                  formatAccessCode(parent),
                  caption: 'تطبيق العائلة: ولي الأمر',
                ),
                qrColumn(
                  accessCodeQrPayload(student),
                  formatAccessCode(student),
                  caption: 'الطالب',
                ),
              ],
            ],
          ),
        ],
      ),
    ),
  );
}
