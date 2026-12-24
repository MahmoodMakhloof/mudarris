import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

void main() {
  // The fingerprints Let's Encrypt publishes: a wrong letter here would trust
  // nobody, or somebody else.
  test('the two roots are the ones Let\'s Encrypt publishes', () {
    expect(
      [
        for (final pem in kLetsEncryptRoots)
          sha256
              .convert(
                base64.decode(
                  pem
                      .split('\n')
                      .where((l) => !l.startsWith('-----'))
                      .join()
                      .trim(),
                ),
              )
              .toString(),
      ],
      [
        '96bcec06264976f37460779acf28c5a7cfe8a3c0aae11a8ffcee05c0bddf08c6',
        '69729b8e15a86efc177a57afb7171dfc64add28c2fca8cf1507e34453ccb1470',
      ],
    );
  });

  test('a phone that knows them already is no trouble', () {
    final context = SecurityContext(withTrustedRoots: true);
    trustServerAuthority(context: context);
    trustServerAuthority(context: context);
  });
}
