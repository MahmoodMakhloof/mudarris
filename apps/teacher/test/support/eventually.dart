import 'package:flutter_test/flutter_test.dart';

/// Waits until [ready]. The test database answers from another isolate, so on a busy machine a few turns of the event loop
/// are not always enough.
Future<void> eventually(bool Function() ready) async {
  final until = DateTime.now().add(const Duration(seconds: 10));
  while (!ready()) {
    if (DateTime.now().isAfter(until)) fail('it never happened');
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}
