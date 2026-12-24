import 'dart:typed_data';

import 'package:flutter/painting.dart'
    show FontWeight, TextAlign, TextDirection;
import 'package:mudarris_design/mudarris_design.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/text_stamps.dart';
import '../exams/paper_sheet.dart' show kLatinOptionLetters, kOptionLetters;
import 'sheet_layout.dart';

/// A question with circles: its number on the question paper and how many options it has.
typedef SheetRow = ({int number, int options});

/// One answer sheet: whose it is, its rows and what its code says. With [filled] (the right circles of each row) it is the
/// teacher's own key, and has no [code].
class AnswerSheet {
  const AnswerSheet({
    required this.layout,
    required this.rows,
    this.code,
    this.byHand = const [],
    this.studentName,
    this.groupName,
    this.modelLetter,
    this.filled,
    this.note,
  });

  final SheetLayout layout;
  final List<SheetRow> rows;
  final SheetCode? code;

  /// The numbers of the questions that have no circles: answered on the question paper and marked by the teacher.
  final List<int> byHand;
  final String? studentName;
  final String? groupName;

  /// `أ`, `ب`… when the class has several models.
  final String? modelLetter;
  final List<Set<int>>? filled;

  /// Said under the circles instead of what is said about [byHand].
  final String? note;
}

/// What is the same on every sheet of an exam.
class AnswerSheetHead {
  const AnswerSheetHead({
    required this.title,
    required this.teacher,
    required this.detail,
    this.ltr = false,
  });

  final String title;
  final String teacher;

  /// Subject, day.
  final String detail;
  final bool ltr;
}

const _mm = PdfPageFormat.mm;

PdfColor _ink(double grey) => PdfColor(grey, grey, grey);

/// The answer sheets of an exam as a PDF: whole pages, or two halves of a page with a line to cut along.
Future<Uint8List> buildAnswerSheets({
  required List<AnswerSheet> sheets,
  required SheetSize size,
  required AnswerSheetHead head,
  required TextStamps stamps,
  void Function(int done)? onPage,
}) async {
  if (sheets.isEmpty) throw ArgumentError('no sheets to print');
  final doc = pw.Document(title: head.title);
  final parts = await _Parts.load(stamps, sheets.first.layout, head);
  final perPage = size == SheetSize.half ? 2 : 1;
  final format = perPage == 2 ? PdfPageFormat.a4.landscape : PdfPageFormat.a4;
  for (var i = 0; i < sheets.length; i += perPage) {
    final page = <pw.Widget>[];
    for (var j = 0; j < perPage && i + j < sheets.length; j++) {
      // The first of the two is the one on the right, as the page is read.
      final slot = perPage == 1 ? 0 : 1 - j;
      page.add(
        pw.Positioned(
          left: slot * size.width * _mm,
          top: 0,
          child: await _sheet(sheets[i + j], parts, stamps),
        ),
      );
    }
    if (perPage == 2) {
      page.add(
        pw.Positioned(
          left: size.width * _mm,
          top: 0,
          child: pw.CustomPaint(
            size: PdfPoint(1, format.height),
            painter: (g, _) => g
              ..setStrokeColor(_ink(0.6))
              ..setLineWidth(0.5)
              ..setLineDashPattern([4, 4])
              ..drawLine(0, 0, 0, format.height)
              ..strokePath(),
          ),
        ),
      );
    }
    doc.addPage(
      pw.Page(
        pageFormat: format,
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Stack(children: page),
      ),
    );
    onPage?.call(i + page.length);
  }
  return doc.save(enableEventLoopBalancing: true);
}

/// The texts every sheet shares.
class _Parts {
  const _Parts({
    required this.letters,
    required this.title,
    required this.teacher,
    required this.detail,
    required this.howTo,
    required this.name,
    required this.group,
    required this.model,
  });

  final List<Stamp> letters;
  final Stamp title;
  final Stamp teacher;
  final Stamp detail;
  final Stamp howTo;
  final Stamp name;
  final Stamp group;
  final Stamp model;

  static Future<_Parts> load(
    TextStamps t,
    SheetLayout l,
    AnswerSheetHead h,
  ) async {
    final full = l.size == SheetSize.full;
    // Beside the code, up to the other corner.
    final room =
        (l.size.width - l.codeAt.x - l.codeSide - l.inset - l.cornerSide - 6) *
        _mm;
    Future<Stamp> line(
      String s,
      double size, {
      bool bold = false,
      int lines = 1,
      double? width,
    }) => t.text(
      s,
      size: size,
      maxWidth: width ?? room,
      maxLines: lines,
      weight: bold ? FontWeight.w700 : FontWeight.w400,
      height: 1.3,
      direction: l.ltr ? TextDirection.ltr : TextDirection.rtl,
      align: TextAlign.start,
    );
    return _Parts(
      letters: [
        for (final s in l.ltr ? kLatinOptionLetters : kOptionLetters)
          await t.text(
            s,
            size: full ? 8 : 7,
            // Grey: a letter must not look like a filled circle to the camera.
            color: MdPalette.muted.withValues(alpha: 0.6),
            height: 1.2,
          ),
      ],
      title: await line(h.title, full ? 15 : 12.5, bold: true),
      teacher: await line(h.teacher, full ? 11 : 9.5, bold: true),
      detail: await line(h.detail, full ? 10 : 8.5),
      howTo: await line(
        l.ltr
            ? 'Fill the whole circle with a dark pen: one circle for each question.'
            : 'ظلّل الدايرة كلها بقلم غامق، دايرة واحدة بس لكل سؤال.',
        full ? 9.5 : 8,
        width: (l.size.width - 2 * l.inset - 2 * l.cornerSide) * _mm,
      ),
      name: await line(l.ltr ? 'Name:' : 'الاسم:', full ? 12 : 10.5),
      group: await line(l.ltr ? 'Group:' : 'المجموعة:', full ? 10.5 : 9.5),
      model: await line(l.ltr ? 'Model' : 'نموذج', full ? 10 : 9),
    );
  }
}

Future<pw.Widget> _sheet(AnswerSheet s, _Parts p, TextStamps stamps) async {
  final l = s.layout;
  final full = l.size == SheetSize.full;
  final w = l.size.width * _mm, height = l.size.height * _mm;
  final dir = l.ltr ? TextDirection.ltr : TextDirection.rtl;
  final name = s.studentName == null
      ? null
      : await stamps.text(
          s.studentName!,
          size: full ? 15 : 13,
          weight: FontWeight.w700,
          height: 1.3,
          maxWidth: (full ? 105 : 62) * _mm,
          maxLines: 1,
          direction: dir,
        );
  final group = s.groupName == null
      ? null
      : await stamps.text(
          s.groupName!,
          size: full ? 10.5 : 9.5,
          height: 1.3,
          maxWidth: (full ? 100 : 55) * _mm,
          maxLines: 1,
          direction: dir,
        );
  final model = s.modelLetter == null
      ? null
      : await stamps.text(
          s.modelLetter!,
          size: full ? 22 : 19,
          weight: FontWeight.w800,
          height: 1.2,
        );

  final hand = s.byHand;
  final under =
      s.note ??
      (hand.isEmpty
          ? null
          : l.ltr
          ? 'Question${hand.length == 1 ? '' : 's'} ${hand.join(', ')}: answer on the question paper.'
          : '${hand.length == 1 ? 'السؤال' : 'الأسئلة'} ${hand.join('، ')}: الإجابة في ورقة الأسئلة.');
  final note = under == null
      ? null
      : await stamps.text(
          under,
          size: full ? 9.5 : 8,
          height: 1.4,
          maxWidth: (l.size.width - 2 * l.inset - 2 * l.cornerSide) * _mm,
          direction: dir,
          align: TextAlign.center,
        );

  // The text side of the page: away from the code, starting where the language starts. [from] is counted from there.
  final edge = (l.inset + l.cornerSide / 2 + 5) * _mm;
  double leftOf(double from, double width) => l.ltr
      ? (l.codeAt.x + l.codeSide + 6) * _mm + from
      : l.size.width * _mm - edge - from - width;
  pw.Widget at(Stamp st, double top, {double from = 0}) => pw.Positioned(
    left: leftOf(from, st.width),
    top: top * _mm,
    child: pw.Image(st.image, width: st.width, height: st.height),
  );

  pw.Widget dots(double top, double from, double width) => pw.Positioned(
    left: leftOf(from, width),
    top: top * _mm,
    child: pw.CustomPaint(
      size: PdfPoint(width, 1),
      painter: (g, size) => g
        ..setStrokeColor(_ink(0.45))
        ..setLineWidth(0.7)
        ..setLineDashPattern([1, 2.5])
        ..drawLine(0, 0, size.x, 0)
        ..strokePath(),
    ),
  );

  final code = l.codeAt;
  final lineTop = full
      ? (title: 18.0, teacher: 25.5, detail: 31.0, name: 41.0, group: 49.5)
      : (title: 15.5, teacher: 21.5, detail: 26.0, name: 33.5, group: 41.0);
  final byHandTop = l.gridBottom + (full ? 7 : 6);

  return pw.SizedBox(
    width: w,
    height: height,
    child: pw.Stack(
      children: [
        _Grid(s, p),
        if (s.code != null)
          pw.Positioned(
            left: code.x * _mm,
            top: code.y * _mm,
            child: pw.BarcodeWidget(
              barcode: pw.Barcode.qrCode(
                errorCorrectLevel: pw.BarcodeQRCorrectionLevel.medium,
              ),
              data: s.code!.encode(),
              width: l.codeSide * _mm,
              height: l.codeSide * _mm,
              color: PdfColors.black,
              drawText: false,
            ),
          ),
        at(p.title, lineTop.title),
        at(p.teacher, lineTop.teacher),
        at(p.detail, lineTop.detail),
        if (s.filled != null && name != null)
          at(name, lineTop.name)
        else
          at(p.name, lineTop.name),
        if (s.filled != null)
          pw.SizedBox()
        else if (name != null)
          at(name, lineTop.name - (full ? 0.9 : 0.8), from: p.name.width + 6)
        else
          dots(
            lineTop.name + p.name.height / _mm * 0.72,
            p.name.width + 6,
            (full ? 95 : 58) * _mm,
          ),
        if (s.filled == null) at(p.group, lineTop.group),
        if (s.filled != null)
          pw.SizedBox()
        else if (group != null)
          at(group, lineTop.group, from: p.group.width + 6)
        else
          dots(
            lineTop.group + p.group.height / _mm * 0.72,
            p.group.width + 6,
            (full ? 60 : 40) * _mm,
          ),
        if (model != null)
          pw.Positioned(
            left: code.x * _mm,
            top: (code.y + l.codeSide + 2) * _mm,
            child: pw.SizedBox(
              width: l.codeSide * _mm,
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.center,
                children: [
                  for (final st in l.ltr ? [p.model, model] : [model, p.model])
                    pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(horizontal: 3),
                      child: pw.Image(
                        st.image,
                        width: st.width,
                        height: st.height,
                      ),
                    ),
                ],
              ),
            ),
          ),
        if (s.filled == null)
          _centred(p.howTo, l, l.gridTop - (full ? 13 : 11)),
        if (note != null) _centred(note, l, byHandTop),
      ],
    ),
  );
}

pw.Widget _centred(Stamp s, SheetLayout l, double top) => pw.Positioned(
  left: (l.size.width * _mm - s.width) / 2,
  top: top * _mm,
  child: pw.Image(s.image, width: s.width, height: s.height),
);

/// The squares the camera looks for, the numbers and the circles, over the whole sheet.
class _Grid extends pw.Widget {
  _Grid(this.sheet, this.parts);

  final AnswerSheet sheet;
  final _Parts parts;
  SheetLayout get l => sheet.layout;

  @override
  void layout(
    pw.Context context,
    pw.BoxConstraints constraints, {
    bool parentUsesSize = false,
  }) => box = PdfRect(0, 0, l.size.width * _mm, l.size.height * _mm);

  @override
  void paint(pw.Context context) {
    super.paint(context);
    final g = context.canvas;
    double x(double mm) => box!.left + mm * _mm;
    double y(double mm) => box!.top - mm * _mm;

    void square(SheetPoint at, double side) => g
      ..drawRect(x(at.x - side / 2), y(at.y + side / 2), side * _mm, side * _mm)
      ..fillPath();

    g
      ..saveContext()
      ..setFillColor(PdfColors.black);
    for (final c in l.corners) {
      square(c, l.cornerSide);
    }
    square(l.head, l.headSide);
    square(l.midLeft, l.midSide);
    square(l.midRight, l.midSide);

    final digits = _digits.getFont(context);
    final size = l.size == SheetSize.full ? 9.5 : 8.5;
    final r = l.bubbleRadius * _mm;
    for (final (i, row) in sheet.rows.indexed) {
      final n = l.number(i);
      final text = '${row.number}';
      final width = digits.stringMetrics(text).advanceWidth * size;
      g
        ..setFillColor(PdfColors.black)
        ..drawString(
          digits,
          size,
          text,
          x(n.x) - width / 2,
          y(n.y) - size * 0.35,
        );
      for (var o = 0; o < row.options; o++) {
        final b = l.bubble(i, o);
        if (sheet.filled?[i].contains(o) ?? false) {
          g
            ..drawEllipse(x(b.x), y(b.y), r, r)
            ..fillPath();
          continue;
        }
        final letter = parts.letters[o];
        g
          ..drawImage(
            letter.image.resolve(context, PdfPoint.zero),
            x(b.x) - letter.width / 2,
            y(b.y) - letter.height / 2,
            letter.width,
            letter.height,
          )
          ..setStrokeColor(_ink(0.25))
          ..setLineWidth(0.7)
          ..drawEllipse(x(b.x), y(b.y), r, r)
          ..strokePath();
      }
    }
    g.restoreContext();
  }
}

final _digits = pw.Font.helveticaBold();
