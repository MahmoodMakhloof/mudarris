import 'dart:ui' show Color;

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// What the printed pages of the app share. Arabic goes on them as a stamp (`text_stamps.dart`), never as text: see there.
const pdfMm = PdfPageFormat.mm;

PdfColor pdfColor(Color c) => PdfColor.fromInt(c.toARGB32());

/// Error correction M: a smudged print still scans.
pw.Barcode pdfQrBarcode() =>
    pw.Barcode.qrCode(errorCorrectLevel: pw.BarcodeQRCorrectionLevel.medium);

/// A code [size] millimetres wide, drawn as shapes.
pw.Widget pdfQr(String data, double size, PdfColor ink) => pw.BarcodeWidget(
  barcode: pdfQrBarcode(),
  data: data,
  width: size * pdfMm,
  height: size * pdfMm,
  color: ink,
  drawText: false,
);
