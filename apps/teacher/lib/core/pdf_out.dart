import 'dart:typed_data';

import 'package:printing/printing.dart';

/// Hands a finished PDF to the phone and says whether it went. Tests replace it.
typedef PdfOut = Future<bool> Function(Uint8List pdf, String name);

/// The phone's print page; false when the print was called off there.
Future<bool> printPdf(Uint8List pdf, String name) =>
    Printing.layoutPdf(name: name, onLayout: (_) async => pdf);

/// The phone's share sheet: most teachers have no printer, so the file goes to the copy shop.
Future<bool> sharePdf(Uint8List pdf, String name) =>
    Printing.sharePdf(bytes: pdf, filename: '$name.pdf');
