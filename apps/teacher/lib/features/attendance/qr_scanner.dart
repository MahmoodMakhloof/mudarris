import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:mudarris_design/mudarris_design.dart';

/// The camera behind one interface, so tests drive scans by hand.
abstract interface class QrScanner {
  /// Raw QR payloads, as they are detected.
  Stream<String> get codes;

  /// The live camera view.
  Widget preview(BuildContext context);

  /// Releases the camera.
  Future<void> dispose();
}

/// Builds the scanner a scan page uses (the app's own override in tests).
typedef QrScannerFactory = QrScanner Function();

/// `mobile_scanner` over the back camera, QR codes only.
class MobileQrScanner implements QrScanner {
  MobileQrScanner()
    : _controller = MobileScannerController(
        formats: const [BarcodeFormat.qrCode],
      );

  final MobileScannerController _controller;
  final _codes = StreamController<String>.broadcast();

  @override
  Stream<String> get codes => _codes.stream;

  @override
  Widget preview(BuildContext context) => MobileScanner(
    controller: _controller,
    onDetect: (capture) {
      for (final b in capture.barcodes) {
        final v = b.rawValue;
        if (v != null && !_codes.isClosed) _codes.add(v);
      }
    },
    errorBuilder: (context, error) => Center(
      child: Padding(
        padding: const EdgeInsetsDirectional.all(MdSpace.s4),
        child: Text(
          error.errorCode == MobileScannerErrorCode.permissionDenied
              ? 'اسمح للتطبيق باستخدام الكاميرا من إعدادات الجهاز.'
              : 'تعذّر تشغيل الكاميرا. اكتب كود الكارت بدلًا من ذلك.',
          textAlign: TextAlign.center,
          style: MdType.body.copyWith(color: MdColors.of(context).textMuted),
        ),
      ),
    ),
  );

  @override
  Future<void> dispose() async {
    await _codes.close();
    await _controller.dispose();
  }
}
