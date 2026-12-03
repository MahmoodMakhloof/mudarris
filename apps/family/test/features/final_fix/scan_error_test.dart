import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_family/core/labels.dart';
import 'package:mudarris_family/features/code_entry/scan_page.dart';

Widget _host(Widget child) => MaterialApp(
  theme: MdTheme.light(),
  locale: const Locale('ar'),
  home: Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(body: child),
  ),
);

void main() {
  testWidgets('B-I5: a denied camera permission has its own message', (
    t,
  ) async {
    await t.pumpWidget(
      _host(
        const ScanErrorView(
          MobileScannerException(
            errorCode: MobileScannerErrorCode.permissionDenied,
          ),
        ),
      ),
    );
    expect(find.text(scanCameraDenied), findsOneWidget);
    expect(find.text(scanCameraUnavailable), findsNothing);
  });

  testWidgets('B-I5: any other camera error keeps the generic message', (
    t,
  ) async {
    await t.pumpWidget(
      _host(
        const ScanErrorView(
          MobileScannerException(
            errorCode: MobileScannerErrorCode.genericError,
          ),
        ),
      ),
    );
    expect(find.text(scanCameraUnavailable), findsOneWidget);
    expect(find.text(scanCameraDenied), findsNothing);
  });
}
