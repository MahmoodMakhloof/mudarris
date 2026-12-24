import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:mudarris_design/mudarris_design.dart';

/// A photo with the code that was seen in it.
typedef SheetShot = ({String code, Uint8List jpeg});

/// The camera over the answer sheets, behind an interface so tests hand it photos.
abstract interface class SheetCamera {
  /// A photo each time a code is in view, a few in a second.
  Stream<SheetShot> get shots;

  Widget preview(BuildContext context);

  /// The light of the phone, for a dim room.
  Future<void> toggleLight();

  Future<void> dispose();
}

typedef SheetCameraFactory = SheetCamera Function();

/// `mobile_scanner` over the back camera, giving back the frame each code was seen in. The frame is asked for in the shape
/// of a page (3 by 4) and large enough for a hundred circles on an A4 sheet.
class MobileSheetCamera implements SheetCamera {
  MobileSheetCamera()
    : _controller = MobileScannerController(
        formats: const [BarcodeFormat.qrCode],
        returnImage: true,
        detectionTimeoutMs: 300,
        cameraResolution: const Size(1440, 1920),
      );

  final MobileScannerController _controller;
  final _shots = StreamController<SheetShot>.broadcast();

  @override
  Stream<SheetShot> get shots => _shots.stream;

  @override
  Widget preview(BuildContext context) => MobileScanner(
    controller: _controller,
    onDetect: (capture) {
      final jpeg = capture.image;
      if (jpeg == null || _shots.isClosed) return;
      for (final b in capture.barcodes) {
        if (b.rawValue case final v?) _shots.add((code: v, jpeg: jpeg));
      }
    },
    errorBuilder: (context, error) => Center(
      child: Padding(
        padding: const EdgeInsetsDirectional.all(MdSpace.s4),
        child: Text(
          error.errorCode == MobileScannerErrorCode.permissionDenied
              ? 'اسمح للتطبيق يستخدم الكاميرا من إعدادات الموبايل.'
              : 'الكاميرا مش راضية تشتغل. سجّل الأوراق ورقة ورقة بدالها.',
          textAlign: TextAlign.center,
          style: MdType.body.copyWith(color: MdPalette.paper),
        ),
      ),
    ),
  );

  @override
  Future<void> toggleLight() => _controller.toggleTorch();

  @override
  Future<void> dispose() async {
    await _shots.close();
    await _controller.dispose();
  }
}
