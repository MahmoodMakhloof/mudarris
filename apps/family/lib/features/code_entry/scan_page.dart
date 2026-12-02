import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../l10n/gen/app_localizations.dart';

/// Full-screen QR scanner. Pops with the raw payload of the first code seen;
/// the caller (the code-entry page) hands it to the cubit, which owns parsing.
class ScanPage extends StatefulWidget {
  const ScanPage({super.key});

  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage> {
  final _controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  bool _done = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_done) return;
    for (final b in capture.barcodes) {
      final v = b.rawValue;
      if (v != null && v.isNotEmpty) {
        _done = true;
        Navigator.of(context).pop(v);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final c = MdColors.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l.scanTitle)),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _onDetect,
            errorBuilder: (context, error) => Center(
              child: MdEmptyState(title: l.scanTitle, body: l.scanUnavailable),
            ),
          ),
          PositionedDirectional(
            start: MdSpace.s4,
            end: MdSpace.s4,
            bottom: MdSpace.s8,
            child: Text(
              l.scanHint,
              textAlign: TextAlign.center,
              style: MdType.body.copyWith(color: c.onSurfaceInverse),
            ),
          ),
        ],
      ),
    );
  }
}
