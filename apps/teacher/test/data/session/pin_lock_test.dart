import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/data/session/pin_lock.dart';

import '../../support/memory_kv.dart';

void main() {
  late MemoryKv kv;
  late PinLock pin;

  setUp(() {
    kv = MemoryKv();
    pin = PinLock(kv);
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

  test(
    'stores sha256(salt + pin) with a 16-byte salt, never the PIN',
    () async {
      await pin.set('482916');
      final all = kv.values.values.join('|');
      expect(all, isNot(contains('482916')));
      final salt = base64Decode(kv.values[PinLock.saltKey]!);
      expect(salt, hasLength(16));
      final expected = sha256.convert([...salt, ...utf8.encode('482916')]);
      expect(kv.values[PinLock.hashKey], expected.toString());
    },
  );

  test('each set uses a fresh salt', () async {
    await pin.set('1234');
    final s1 = kv.values[PinLock.saltKey];
    await pin.set('1234');
    expect(kv.values[PinLock.saltKey], isNot(s1));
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
    expect(await PinLock(kv).verify('1234'), const PinResult.lockedOut());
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
}
