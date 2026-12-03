import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_family/features/lan_exam/lan_discovery.dart';

List<int> beacon({
  String app = 'mudarris-exam/1',
  Object port = 8080,
  String tenant = 'tA',
  String exam = 'e1',
}) => utf8.encode(
  jsonEncode({'app': app, 'port': port, 'tenantId': tenant, 'examId': exam}),
);

void main() {
  const mine = {'tA'};

  test('a good beacon from a private sender is accepted', () {
    final s = LanDiscovery.parse(beacon(), '192.168.43.1', mine)!;
    expect(s.ip, '192.168.43.1');
    expect(s.port, 8080);
    expect(s.tenantId, 'tA');
    expect(s.examId, 'e1');
    expect(s.base.toString(), 'http://192.168.43.1:8080');
  });

  test('a beacon from 8.8.8.8 is ignored', () {
    expect(LanDiscovery.parse(beacon(), '8.8.8.8', mine), isNull);
    expect(LanDiscovery.parse(beacon(), '127.0.0.1', mine), isNull);
    expect(LanDiscovery.parse(beacon(), '172.32.0.1', mine), isNull);
  });

  test('private ranges: boundaries', () {
    for (final ip in [
      '10.0.0.1',
      '10.255.255.254',
      '172.16.0.1',
      '172.31.255.1',
      '192.168.0.1',
    ]) {
      expect(isPrivateIpv4(ip), isTrue, reason: ip);
    }
    for (final ip in [
      '169.254.1.1',
      '172.15.0.1',
      '172.32.0.1',
      '192.169.0.1',
      '11.0.0.1',
      '1.2.3',
      '::1',
      '192.168.0.256',
      '',
    ]) {
      expect(isPrivateIpv4(ip), isFalse, reason: ip);
    }
  });

  test('a beacon for a tenant not in the keyring is ignored', () {
    expect(
      LanDiscovery.parse(beacon(tenant: 'tZ'), '192.168.1.5', mine),
      isNull,
    );
  });

  test('other apps, bad ports and junk are ignored', () {
    expect(
      LanDiscovery.parse(beacon(app: 'badawy-exam/1'), '10.0.0.2', mine),
      isNull,
    );
    expect(LanDiscovery.parse(beacon(port: 0), '10.0.0.2', mine), isNull);
    expect(LanDiscovery.parse(beacon(port: '80'), '10.0.0.2', mine), isNull);
    expect(LanDiscovery.parse(utf8.encode('nope'), '10.0.0.2', mine), isNull);
    expect(LanDiscovery.parse([0xff, 0xfe], '10.0.0.2', mine), isNull);
  });

  test(
    'listen yields each distinct server once and reads tenants live',
    () async {
      final src = StreamController<LanDatagram>();
      var tenants = <String>{};
      final d = LanDiscovery(
        source: (port) {
          expect(port, 45454);
          return src.stream;
        },
      );
      final got = <LanServer>[];
      final sub = d.listen(tenantIds: () async => tenants).listen(got.add);
      src.add((data: beacon(), ip: '192.168.1.5')); // tenant unknown yet
      tenants = {'tA'}; // a key is added while listening
      src.add((data: beacon(), ip: '192.168.1.5'));
      src.add((data: beacon(), ip: '192.168.1.5')); // duplicate
      src.add((data: beacon(), ip: '8.8.8.8'));
      src.add((data: beacon(), ip: '192.168.1.6'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(got.map((s) => s.ip), ['192.168.1.5', '192.168.1.6']);
      await sub.cancel();
      await src.close();
    },
  );
}
