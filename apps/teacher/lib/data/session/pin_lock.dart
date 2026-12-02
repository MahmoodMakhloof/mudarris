import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:mudarris_api/mudarris_api.dart';

import '../secure/secure_kv.dart';

/// The outcome of [PinLock.verify].
sealed class PinResult {
  const PinResult();

  const factory PinResult.ok() = PinOk;
  const factory PinResult.wrong(int remaining) = PinWrong;
  const factory PinResult.lockedOut() = PinLockedOut;
}

final class PinOk extends PinResult {
  const PinOk();

  @override
  bool operator ==(Object other) => other is PinOk;

  @override
  int get hashCode => 1;

  @override
  String toString() => 'PinResult.ok';
}

final class PinWrong extends PinResult {
  const PinWrong(this.remaining);

  /// Tries left before [PinLockedOut].
  final int remaining;

  @override
  bool operator ==(Object other) =>
      other is PinWrong && other.remaining == remaining;

  @override
  int get hashCode => remaining;

  @override
  String toString() => 'PinResult.wrong($remaining)';
}

final class PinLockedOut extends PinResult {
  const PinLockedOut();

  @override
  bool operator ==(Object other) => other is PinLockedOut;

  @override
  int get hashCode => 2;

  @override
  String toString() => 'PinResult.lockedOut';
}

/// The optional app-lock PIN (4 to 6 digits).
///
/// Only `sha256(salt + pin)` and its 16-byte random salt are stored, in secure
/// storage; never the PIN. Five wrong tries in a row lock it out until a password
/// login ([resetFailures]); the counter is persisted, so killing the app does not
/// reset it.
class PinLock {
  PinLock(this._kv, {Random? random}) : _random = random ?? Random.secure();

  final SecureKv _kv;
  final Random _random;

  static const hashKey = 'pin_hash';
  static const saltKey = 'pin_salt';
  static const failuresKey = 'pin_failures';

  static const maxTries = 5;
  static const saltLength = 16;

  /// The lock screen shows on resume after this long in the background.
  static const lockAfter = Duration(minutes: 5);

  static final _pinPattern = RegExp(r'^[0-9]{4,6}$');

  /// Arabic-Indic and Persian digits are accepted (normalised to ASCII).
  static String? normalize(String pin) {
    final p = normalizeDigits(pin);
    return _pinPattern.hasMatch(p) ? p : null;
  }

  Future<bool> isSet() async => (await _kv.read(hashKey)) != null;

  /// Sets (or replaces) the PIN. Throws [ArgumentError] unless it is 4 to 6 digits.
  Future<void> set(String pin) async {
    final p = normalize(pin);
    if (p == null) throw ArgumentError('PIN must be 4 to 6 digits');
    final salt = List<int>.generate(saltLength, (_) => _random.nextInt(256));
    await _kv.write(saltKey, base64Encode(salt));
    await _kv.write(hashKey, _hash(salt, p));
    await _kv.delete(failuresKey);
  }

  Future<PinResult> verify(String pin) async {
    final failures = await _failures();
    if (failures >= maxTries) return const PinResult.lockedOut();
    final hash = await _kv.read(hashKey);
    final saltB64 = await _kv.read(saltKey);
    final p = normalize(pin);
    var ok = false;
    if (hash != null && saltB64 != null && p != null) {
      ok = _constantTimeEquals(_hash(base64Decode(saltB64), p), hash);
    }
    if (ok) {
      if (failures != 0) await _kv.delete(failuresKey);
      return const PinResult.ok();
    }
    final next = failures + 1;
    await _kv.write(failuresKey, '$next');
    return next >= maxTries
        ? const PinResult.lockedOut()
        : PinResult.wrong(maxTries - next);
  }

  /// After a successful password login.
  Future<void> resetFailures() => _kv.delete(failuresKey);

  Future<void> clear() async {
    await _kv.delete(hashKey);
    await _kv.delete(saltKey);
    await _kv.delete(failuresKey);
  }

  static bool shouldLockOnResume({
    required DateTime? pausedAt,
    required DateTime now,
  }) => pausedAt != null && now.difference(pausedAt) >= lockAfter;

  Future<int> _failures() async =>
      int.tryParse(await _kv.read(failuresKey) ?? '') ?? 0;

  static String _hash(List<int> salt, String pin) =>
      sha256.convert([...salt, ...utf8.encode(pin)]).toString();

  static bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }
}
