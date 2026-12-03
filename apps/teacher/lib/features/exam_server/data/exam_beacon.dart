import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// Announces the exam server on the local network (docs/LAN_EXAM_PROTOCOL.md
/// "Discovery"): once a second a UDP broadcast datagram
/// `{"app":"mudarris-exam/1","port":8080,"tenantId":"..","examId":".."}` goes to
/// [port]. The kiosk ignores a beacon whose `app`, `tenantId` or `examId` it
/// does not expect. A beacon proves nothing: the kiosk checks the server proof.
class ExamBeacon {
  /// [port] is the UDP port to broadcast to; tests pass another one (they never
  /// bind 45454).
  ExamBeacon({
    this.port = defaultPort,
    this.interval = const Duration(seconds: 1),
  });

  /// UDP port the kiosk listens on.
  static const defaultPort = 45454;

  /// Identifies our datagrams among anything else on that port.
  static const magic = 'mudarris-exam/1';

  final int port;
  final Duration interval;

  RawDatagramSocket? _socket;
  Timer? _timer;

  bool get isRunning => _socket != null;

  /// The datagram body.
  static List<int> payload({
    required int serverPort,
    required String tenantId,
    required String examId,
  }) => utf8.encode(
    jsonEncode({
      'app': magic,
      'port': serverPort,
      'tenantId': tenantId,
      'examId': examId,
    }),
  );

  /// Broadcast addresses to send to: the limited broadcast, plus the /24
  /// broadcast of every private IPv4 interface (some routers and phones drop
  /// 255.255.255.255 but pass the subnet's own broadcast).
  static Set<String> targetsFor(Iterable<String> localIps) {
    final targets = <String>{'255.255.255.255'};
    for (final ip in localIps) {
      if (!isPrivateIpv4(ip)) continue;
      final parts = ip.split('.');
      targets.add('${parts[0]}.${parts[1]}.${parts[2]}.255');
    }
    return targets;
  }

  static bool isPrivateIpv4(String ip) {
    final p = ip.split('.').map(int.tryParse).toList();
    if (p.length != 4 || p.any((n) => n == null || n < 0 || n > 255)) {
      return false;
    }
    final a = p[0]!, b = p[1]!;
    return a == 10 ||
        (a == 172 && b >= 16 && b <= 31) ||
        (a == 192 && b == 168);
  }

  Future<void> start({
    required int serverPort,
    required String tenantId,
    required String examId,
  }) async {
    await stop();
    try {
      final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      socket.broadcastEnabled = true;
      _socket = socket;
      final body = payload(
        serverPort: serverPort,
        tenantId: tenantId,
        examId: examId,
      );
      Future<void> tick() async {
        final s = _socket;
        if (s == null) return;
        var ips = const <String>[];
        try {
          final interfaces = await NetworkInterface.list(
            type: InternetAddressType.IPv4,
          );
          ips = [
            for (final i in interfaces)
              for (final a in i.addresses) a.address,
          ];
        } on Object {
          // Fall back to the limited broadcast only.
        }
        for (final t in targetsFor(ips)) {
          try {
            s.send(body, InternetAddress(t), port);
          } on Object {
            // A network without broadcast: the kiosk's sweep still finds us.
          }
        }
      }

      unawaited(tick());
      _timer = Timer.periodic(interval, (_) => tick());
    } on Object catch (e) {
      debugPrint('Exam beacon could not start: $e');
      await stop();
    }
  }

  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
    _socket?.close();
    _socket = null;
  }
}
