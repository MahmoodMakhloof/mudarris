import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/pdf_kit.dart';
import '../../core/text_stamps.dart';

/// What the poster says.
class PagePoster {
  const PagePoster({
    required this.name,
    required this.subject,
    required this.grades,
    required this.address,
    required this.canRegister,
    this.accent = MdAccent.green,
    this.logo,
    this.phone,
  });

  /// `مستر أحمد حسن`.
  final String name;

  /// `مدرس فيزياء`; empty when he named no subject.
  final String subject;
  final List<String> grades;

  /// Without `https://`: a person can type it.
  final String address;

  /// The page takes registrations.
  final bool canRegister;
  final MdAccent accent;
  final Uint8List? logo;
  final String? phone;
}

/// An A4 page to hang on the door of the class: his name, and a code that opens his page. [compress] only exists so tests
/// can read the Latin text out of the bytes.
Future<Uint8List> buildPagePoster(
  PagePoster p, {
  @visibleForTesting bool compress = true,
}) async {
  final t = TextStamps(dpi: 200);
  const wide = 182 * pdfMm;
  Future<Stamp> on(
    String text,
    double size, {
    FontWeight weight = FontWeight.w400,
    int maxLines = 2,
  }) => t.text(
    text,
    size: size,
    weight: weight,
    height: 1.25,
    color: p.accent.on,
    maxWidth: wide,
    maxLines: maxLines,
    align: TextAlign.center,
    direction: TextDirection.rtl,
    clear: true,
  );
  Future<Stamp> under(
    String text,
    double size, {
    FontWeight weight = FontWeight.w700,
    Color color = MdPalette.ink,
  }) => t.text(
    text,
    size: size,
    weight: weight,
    height: 1.25,
    color: color,
    maxWidth: wide,
  );
  final name = await on(
    p.name,
    p.name.length > 20 ? 44 : 56,
    weight: FontWeight.w800,
  );
  final subject = p.subject.isEmpty ? null : await on(p.subject, 28);
  final grades = p.grades.isEmpty ? null : await on(p.grades.join('، '), 18);
  final call = await under(
    p.canRegister ? 'صوّر الكود وسجّل ابنك' : 'صوّر الكود وشوف المواعيد',
    40,
    weight: FontWeight.w800,
  );
  final address = await under(p.address, 22);
  final phone = p.phone == null
      ? null
      : (
          await under(
            'للحجز والاستفسار',
            19,
            weight: FontWeight.w400,
            color: MdPalette.muted,
          ),
          await under(p.phone!, 22),
        );

  final doc = pw.Document(compress: compress);
  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: pw.EdgeInsets.zero,
      build: (_) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          pw.Container(
            height: 116 * pdfMm,
            color: pdfColor(p.accent.color),
            padding: const pw.EdgeInsets.symmetric(vertical: 6 * pdfMm),
            alignment: pw.Alignment.center,
            // The library leaves out what does not fit; a long name with a logo is made smaller, all of it.
            child: pw.FittedBox(
              fit: pw.BoxFit.scaleDown,
              child: pw.Column(
                mainAxisSize: pw.MainAxisSize.min,
                children: [
                  if (p.logo case final logo?) ...[
                    pw.Container(
                      padding: const pw.EdgeInsets.all(1.6 * pdfMm),
                      decoration: pw.BoxDecoration(
                        color: pdfColor(MdPalette.paper),
                        borderRadius: pw.BorderRadius.circular(9 * pdfMm),
                      ),
                      child: pw.ClipRRect(
                        horizontalRadius: 7.6 * pdfMm,
                        verticalRadius: 7.6 * pdfMm,
                        child: pw.Image(
                          pw.MemoryImage(logo),
                          width: 32 * pdfMm,
                          height: 32 * pdfMm,
                        ),
                      ),
                    ),
                    pw.SizedBox(height: 3 * pdfMm),
                  ],
                  name.at(wide),
                  pw.SizedBox(height: 1.5 * pdfMm),
                  ?subject?.at(wide),
                  if (grades != null) ...[
                    pw.SizedBox(height: 2 * pdfMm),
                    grades.at(wide),
                  ],
                ],
              ),
            ),
          ),
          pw.Expanded(
            child: pw.Column(
              mainAxisAlignment: pw.MainAxisAlignment.center,
              children: [
                call.at(wide),
                pw.SizedBox(height: 6 * pdfMm),
                pdfQr('https://${p.address}', 82, pdfColor(MdPalette.ink)),
                pw.SizedBox(height: 5 * pdfMm),
                address.at(wide),
                if (phone case (final label, final number)) ...[
                  pw.SizedBox(height: 2 * pdfMm),
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.center,
                    children: [
                      number.at(),
                      pw.SizedBox(width: 3 * pdfMm),
                      label.at(),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    ),
  );
  return doc.save();
}
