import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:mudarris_api/mudarris_api.dart';

import '../secure/pbkdf2.dart';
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
/// Ruling P3-PIN: the PIN is stored only as one versioned record in secure
/// storage, `v2$pbkdf2-sha256$<iterations>$<salt b64>$<hash b64>`
/// (PBKDF2-HMAC-SHA256, 210000 iterations, 16-byte random salt, 32-byte hash);
/// never the PIN. One write, so a crash cannot pair a salt with another hash.
/// The old Task 12 form (`pin_hash` = hex `sha256(salt + pin)`, salt in
/// `pin_salt`) still verifies and is rewritten as v2 on the next right PIN.
///
/// Five wrong tries in a row lock it out until a password login
/// ([resetFailures]); the counter is persisted, so killing the app does not
/// reset it.
class PinLock {
  PinLock(this._kv, {Random? random, this.iterations = defaultIterations})
    : _random = random ?? Random.secure();

  final SecureKv _kv;
  final Random _random;

  /// PBKDF2 cost for records written by this instance (a stored record carries
  /// its own count, so verification never depends on this).
  final int iterations;

  static const hashKey = 'pin_hash';

  /// The salt of the legacy sha256 form only; v2 keeps the salt in its record.
  static const legacySaltKey = 'pin_salt';
  static const failuresKey = 'pin_failures';

  static const defaultIterations = 210000;
  static const maxTries = 5;
  static const saltLength = 16;
  static const _v2 = 'v2';
  static const _alg = 'pbkdf2-sha256';

  /// The lock screen shows on resume after this long in the background.
  static const lockAfter = Duration(minutes: 5);

  static final _pinPattern = RegExp(r'^[0-9]{4,6}$');

  /// Arabic-Indic and Persian digits are accepted (normalised to ASCII).
  static String? normalize(String pin) {
    final p = normalizeDigits(pin);
    return _pinPattern.hasMatch(p) ? p : null;
  }

  /// Fails closed: if the PIN record cannot be read, the PIN counts as set, so
  /// the lock screen shows (and [verify] then reports [PinLockedOut]).
  Future<bool> isSet() async {
    try {
      return (await _kv.read(hashKey)) != null;
    } catch (_) {
      return true;
    }
  }

  /// Sets (or replaces) the PIN. Throws [ArgumentError] unless it is 4 to 6 digits.
  Future<void> set(String pin) async {
    final p = normalize(pin);
    if (p == null) throw ArgumentError('PIN must be 4 to 6 digits');
    await _writeRecord(p);
    await _kv.delete(failuresKey);
  }

  /// Tail of the verify queue: checks run one at a time, so concurrent submits
  /// can never read the same failure count and exceed [maxTries].
  Future<void> _tail = Future<void>.value();

  /// Fails closed: a secure-storage read error is [PinLockedOut] (password
  /// login), never "no PIN" and never a reset failure counter. Serialised.
  Future<PinResult> verify(String pin) {
    final result = _tail.then((_) => _verify(pin));
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<PinResult> _verify(String pin) async {
    final int failures;
    final String? stored;
    final String? legacySalt;
    try {
      failures = await _failures();
      if (failures >= maxTries) return const PinResult.lockedOut();
      stored = await _kv.read(hashKey);
      legacySalt = stored == null || stored.startsWith('$_v2\$')
          ? null
          : await _kv.read(legacySaltKey);
    } catch (_) {
      return const PinResult.lockedOut();
    }
    final p = normalize(pin);
    var ok = false;
    var legacy = false;
    if (stored != null && p != null) {
      if (stored.startsWith('$_v2\$')) {
        ok = await _verifyV2(stored, p);
      } else {
        legacy = true;
        final saltB64 = legacySalt;
        ok =
            saltB64 != null &&
            _constantTimeEquals(
              utf8.encode(_legacyHash(base64Decode(saltB64), p)),
              utf8.encode(stored),
            );
      }
    }
    if (ok) {
      if (legacy) {
        // Migrate: one write of the v2 record, then drop the legacy salt.
        await _writeRecord(p!);
        await _kv.delete(legacySaltKey);
      }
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
    await _kv.delete(legacySaltKey);
    await _kv.delete(failuresKey);
  }

  /// Form for the app lifecycle. [inBackground] is monotonic (a `Stopwatch`),
  /// which stops while the device sleeps; [wallElapsed] covers that. Locks when
  /// either reaches [lockAfter]. A negative wall delta (clock set back) counts
  /// as zero; the monotonic side still covers that case.
  static bool shouldLockAfter(Duration? inBackground, {Duration? wallElapsed}) {
    if (inBackground != null && inBackground >= lockAfter) return true;
    return wallElapsed != null && wallElapsed >= lockAfter;
  }

  static bool shouldLockOnResume({
    required DateTime? pausedAt,
    required DateTime now,
  }) => pausedAt != null && now.difference(pausedAt) >= lockAfter;

  Future<int> _failures() async =>
      int.tryParse(await _kv.read(failuresKey) ?? '') ?? 0;

  Future<void> _writeRecord(String pin) async {
    final salt = Uint8List.fromList(
      List<int>.generate(saltLength, (_) => _random.nextInt(256)),
    );
    final hash = await _derive(pin, salt, iterations);
    await _kv.write(
      hashKey,
      [
        _v2,
        _alg,
        '$iterations',
        base64Encode(salt),
        base64Encode(hash),
      ].join(r'$'),
    );
  }

  static Future<bool> _verifyV2(String record, String pin) async {
    final parts = record.split(r'$');
    if (parts.length != 5 || parts[1] != _alg) return false;
    final n = int.tryParse(parts[2]);
    if (n == null || n < 1) return false;
    try {
      final salt = base64Decode(parts[3]);
      final want = base64Decode(parts[4]);
      return _constantTimeEquals(await _derive(pin, salt, n), want);
    } on FormatException {
      return false;
    }
  }

  /// PBKDF2 off the UI isolate (about half a second at 210000 iterations).
  static Future<Uint8List> _derive(String pin, List<int> salt, int n) =>
      Isolate.run(
        () => pbkdf2HmacSha256(
          password: utf8.encode(pin),
          salt: salt,
          iterations: n,
        ),
      );

  static String _legacyHash(List<int> salt, String pin) =>
      sha256.convert([...salt, ...utf8.encode(pin)]).toString();

  static bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}
