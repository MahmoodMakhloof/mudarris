import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/data/secure/pbkdf2.dart';
import 'package:mudarris_teacher/data/session/pin_lock.dart';

import '../../support/memory_kv.dart';

/// Secure storage whose reads fail (Keystore error).
class _ThrowingKv extends MemoryKv {
  _ThrowingKv({this.failOn});

  /// Only this key fails; null = every read fails.
  final String? failOn;

  @override
  Future<String?> read(String key) async {
    if (failOn == null || failOn == key) throw StateError('keystore');
    return super.read(key);
  }
}

void main() {
  late MemoryKv kv;
  late PinLock pin;

  setUp(() {
    kv = MemoryKv();
    // Low cost for speed; the stored record carries its own iteration count.
    pin = PinLock(kv, iterations: 1000);
  });

  test('accepts 4 to 6 digits only', () async {
    for (final bad in ['123', '1234567', '12a4', '', '12 34']) {
      expect(() => pin.set(bad), throwsArgumentError, reason: bad);
    }
    await pin.set('1234');
    await pin.set('123456');
    expect(await pin.isSet(), isTrue);
  });

  test('Arabic-Indic digits are normalised', () async {
    await pin.set('١٢٣٤');
    expect(await pin.verify('1234'), const PinResult.ok());
  });

  test('ruling P3-PIN: PBKDF2-HMAC-SHA256, 210000 iterations by default', () {
    expect(PinLock.defaultIterations, 210000);
    expect(PinLock.saltLength, 16);
  });

  test(
    'stores a versioned PBKDF2 record with a 16-byte salt, never the PIN',
    () async {
      await pin.set('482916');
      final all = kv.values.values.join('|');
      expect(all, isNot(contains('482916')));
      final parts = kv.values[PinLock.hashKey]!.split(r'$');
      expect(parts, hasLength(5));
      expect(parts[0], 'v2');
      expect(parts[1], 'pbkdf2-sha256');
      expect(parts[2], '1000');
      final salt = base64Decode(parts[3]);
      expect(salt, hasLength(16));
      final expected = pbkdf2HmacSha256(
        password: utf8.encode('482916'),
        salt: salt,
        iterations: 1000,
      );
      expect(base64Decode(parts[4]), expected);
      // One atomic record: no separate salt entry.
      expect(kv.values.containsKey(PinLock.legacySaltKey), isFalse);
    },
  );

  test('default cost really is used for a new PIN', () async {
    final p = PinLock(kv);
    await p.set('2468');
    expect(kv.values[PinLock.hashKey]!.split(r'$')[2], '210000');
    expect(await p.verify('2468'), const PinResult.ok());
    expect(await p.verify('1357'), const PinResult.wrong(4));
  });

  test('right and wrong PIN against a PBKDF2 record', () async {
    await pin.set('2468');
    expect(await pin.verify('2468'), const PinResult.ok());
    expect(await pin.verify('2469'), const PinResult.wrong(4));
    expect(await pin.verify('garbage'), const PinResult.wrong(3));
  });

  group('migration from the old sha256(salt + pin) form', () {
    void seedLegacy(String p) {
      final salt = List<int>.generate(16, (i) => i + 1);
      kv.values[PinLock.legacySaltKey] = base64Encode(salt);
      kv.values[PinLock.hashKey] = sha256.convert([
        ...salt,
        ...utf8.encode(p),
      ]).toString();
    }

    test('a wrong PIN is refused and nothing is migrated', () async {
      seedLegacy('1234');
      final before = Map.of(kv.values);
      expect(await pin.isSet(), isTrue);
      expect(await pin.verify('9999'), const PinResult.wrong(4));
      expect(kv.values[PinLock.hashKey], before[PinLock.hashKey]);
      expect(kv.values[PinLock.legacySaltKey], before[PinLock.legacySaltKey]);
    });

    test('the right PIN unlocks and rewrites the record as PBKDF2', () async {
      seedLegacy('1234');
      expect(await pin.verify('1234'), const PinResult.ok());
      expect(kv.values[PinLock.hashKey], startsWith(r'v2$pbkdf2-sha256$'));
      expect(kv.values.containsKey(PinLock.legacySaltKey), isFalse);
      // The new record verifies; the old hash is gone.
      expect(await pin.verify('1234'), const PinResult.ok());
      expect(await pin.verify('4321'), const PinResult.wrong(4));
    });
  });

  test('each set uses a fresh salt', () async {
    await pin.set('1234');
    final s1 = kv.values[PinLock.hashKey]!.split(r'$')[3];
    await pin.set('1234');
    expect(kv.values[PinLock.hashKey]!.split(r'$')[3], isNot(s1));
  });

  test('wrong tries count down, 5 wrong tries lock out', () async {
    await pin.set('1234');
    for (var remaining = 4; remaining >= 1; remaining--) {
      expect(await pin.verify('0000'), PinResult.wrong(remaining));
    }
    expect(await pin.verify('0000'), const PinResult.lockedOut());
    // Locked out: even the right PIN is refused until a password login.
    expect(await pin.verify('1234'), const PinResult.lockedOut());
    // The counter survives a new PinLock (an app restart).
    expect(
      await PinLock(kv, iterations: 1000).verify('1234'),
      const PinResult.lockedOut(),
    );
    await pin.resetFailures();
    expect(await pin.verify('1234'), const PinResult.ok());
  });

  test('a right PIN resets the counter', () async {
    await pin.set('1234');
    await pin.verify('0000');
    await pin.verify('0000');
    expect(await pin.verify('1234'), const PinResult.ok());
    expect(await pin.verify('0000'), const PinResult.wrong(4));
  });

  test('clear removes the PIN', () async {
    await pin.set('1234');
    await pin.clear();
    expect(await pin.isSet(), isFalse);
    expect(kv.values.keys.where((k) => k.startsWith('pin_')), isEmpty);
  });

  test('locks on resume only after 5 minutes in the background', () {
    final t0 = DateTime.utc(2026, 12, 1, 10);
    expect(
      PinLock.shouldLockOnResume(
        pausedAt: t0,
        now: t0.add(const Duration(minutes: 4, seconds: 59)),
      ),
      isFalse,
    );
    expect(
      PinLock.shouldLockOnResume(
        pausedAt: t0,
        now: t0.add(const Duration(minutes: 5)),
      ),
      isTrue,
    );
    expect(PinLock.shouldLockOnResume(pausedAt: null, now: t0), isFalse);
  });

  group('fails closed on secure-storage read errors', () {
    test('isSet is true when the record cannot be read', () async {
      expect(await PinLock(_ThrowingKv()).isSet(), isTrue);
    });

    test('verify is lockedOut, nothing written, when reads fail', () async {
      for (final failOn in [null, PinLock.failuresKey, PinLock.hashKey]) {
        final kv = _ThrowingKv(failOn: failOn);
        await PinLock(kv, iterations: 1000).set('1234');
        kv.log.clear();
        expect(
          await PinLock(kv, iterations: 1000).verify('1234'),
          const PinResult.lockedOut(),
          reason: '$failOn',
        );
        expect(kv.log, isEmpty, reason: 'counter not reset, record kept');
      }
    });
  });

  test('concurrent wrong tries are serialised and never exceed 5', () async {
    await pin.set('1234');
    final results = await Future.wait([
      for (var i = 0; i < 8; i++) pin.verify('0000'),
    ]);
    expect(results.take(5), [
      const PinResult.wrong(4),
      const PinResult.wrong(3),
      const PinResult.wrong(2),
      const PinResult.wrong(1),
      const PinResult.lockedOut(),
    ]);
    expect(results.skip(5), everyElement(const PinResult.lockedOut()));
    expect(kv.values[PinLock.failuresKey], '5');
  });

  test('shouldLockAfter uses the monotonic background time', () {
    expect(PinLock.shouldLockAfter(null), isFalse);
    expect(PinLock.shouldLockAfter(const Duration(minutes: 4)), isFalse);
    expect(PinLock.shouldLockAfter(const Duration(minutes: 5)), isTrue);
  });

  test('shouldLockAfter locks on either clock; negative wall counts as 0', () {
    const s = Duration(seconds: 5);
    expect(
      PinLock.shouldLockAfter(s, wallElapsed: const Duration(hours: 1)),
      isTrue,
    );
    expect(
      PinLock.shouldLockAfter(s, wallElapsed: const Duration(minutes: 1)),
      isFalse,
    );
    expect(
      PinLock.shouldLockAfter(s, wallElapsed: const Duration(hours: -1)),
      isFalse,
    );
    expect(
      PinLock.shouldLockAfter(
        const Duration(minutes: 6),
        wallElapsed: const Duration(hours: -1),
      ),
      isTrue,
    );
    expect(PinLock.shouldLockAfter(null, wallElapsed: null), isFalse);
  });
}
