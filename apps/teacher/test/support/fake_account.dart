import 'dart:typed_data';

import 'package:mudarris_api/mudarris_api.dart';

/// The teacher's own account on a server that answers at once. The password is `secret123`.
class FakeAccountApi implements AccountApi {
  FakeAccountApi({this.asked});

  DateTime? asked;

  /// Thrown by the next call, whichever it is.
  Object? error;
  int exports = 0;

  Future<T> _answer<T>(T Function() f) async {
    final e = error;
    error = null;
    if (e != null) throw e;
    return f();
  }

  @override
  Future<Uint8List> export() => _answer(() {
    exports++;
    return Uint8List.fromList([80, 75, 3, 4]);
  });

  @override
  Future<DateTime?> erasureRequestedAt() => _answer(() => asked);

  @override
  Future<DateTime?> requestErasure(String password) => _answer(() {
    if (password != 'secret123') {
      throw const ApiException(
        status: 400,
        code: 'wrong_password',
        message: '',
      );
    }
    return asked = DateTime.utc(2026, 12, 24, 10);
  });

  @override
  Future<void> withdrawErasure() => _answer(() => asked = null);
}
