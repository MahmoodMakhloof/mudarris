import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A teacher's exam server heard on the LAN.
class LanServer {
  const LanServer({
    required this.ip,
    required this.port,
    required this.tenantId,
    required this.examId,
  });
  final String ip;
  final int port;
  final String tenantId;
  final String examId;

  Uri get base => Uri(scheme: 'http', host: ip, port: port);

  @override
  bool operator ==(Object other) =>
      other is LanServer &&
      other.ip == ip &&
      other.port == port &&
      other.tenantId == tenantId &&
      other.examId == examId;
  @override
  int get hashCode => Object.hash(ip, port, tenantId, examId);
  @override
  String toString() => 'LanServer($ip:$port)';
}

/// One UDP datagram.
typedef LanDatagram = ({List<int> data, String ip});

/// Opens the UDP socket on a port (tests override it).
typedef DatagramSource = Stream<LanDatagram> Function(int port);

const lanBeaconMagic = 'mudarris-exam/1';
const lanBeaconPort = 45454;

bool isPrivateIpv4(String ip) {
  final p = ip.split('.').map(int.tryParse).toList();
  if (p.length != 4 || p.any((n) => n == null || n < 0 || n > 255)) {
    return false;
  }
  final a = p[0]!, b = p[1]!;
  return a == 10 || (a == 172 && b >= 16 && b <= 31) || (a == 192 && b == 168);
}

/// Listens for the teacher app's beacon (`docs/LAN_EXAM_PROTOCOL.md`). A beacon
/// proves nothing: [LanClient.verify] still has to pass.
class LanDiscovery {
  LanDiscovery({DatagramSource? source}) : _source = source ?? _udp;
  final DatagramSource _source;

  /// Reads one datagram: null unless it is our app, from a private IPv4 sender,
  /// for a tenant in [tenantIds] (the keyring's), with a sane port and ids.
  static LanServer? parse(
    List<int> data,
    String senderIp,
    Set<String> tenantIds,
  ) {
    if (!isPrivateIpv4(senderIp)) return null;
    try {
      final j = jsonDecode(utf8.decode(data));
      if (j is! Map || j['app'] != lanBeaconMagic) return null;
      final port = j['port'];
      final tenant = j['tenantId'];
      final exam = j['examId'];
      if (port is! int || port < 1 || port > 65535) return null;
      if (tenant is! String || exam is! String || exam.isEmpty) return null;
      if (!tenantIds.contains(tenant)) return null;
      return LanServer(
        ip: senderIp,
        port: port,
        tenantId: tenant,
        examId: exam,
      );
    } catch (_) {
      return null;
    }
  }

  /// Distinct servers heard. [tenantIds] is read on every datagram, so a key
  /// added while listening counts at once.
  Stream<LanServer> listen({
    int port = lanBeaconPort,
    required Future<Set<String>> Function() tenantIds,
  }) {
    // Not `async*`: cancelling an async* generator waits for its next event.
    final seen = <LanServer>{};
    StreamSubscription<LanDatagram>? sub;
    late StreamController<LanServer> out;
    out = StreamController<LanServer>(
      onListen: () {
        sub = _source(port).listen(
          (d) async {
            final s = parse(d.data, d.ip, await tenantIds());
            if (s != null && !out.isClosed && seen.add(s)) out.add(s);
          },
          onError: out.addError,
          onDone: out.close,
        );
      },
      onCancel: () => sub?.cancel(),
    );
    return out.stream;
  }

  static Stream<LanDatagram> _udp(int port) {
    late StreamController<LanDatagram> c;
    RawDatagramSocket? socket;
    c = StreamController<LanDatagram>(
      onListen: () async {
        try {
          socket = await RawDatagramSocket.bind(
            InternetAddress.anyIPv4,
            port,
            reuseAddress: true,
          );
          if (c.isClosed) {
            socket?.close();
            return;
          }
          socket!.listen((e) {
            if (e != RawSocketEvent.read) return;
            final d = socket?.receive();
            if (d != null && !c.isClosed) {
              c.add((data: d.data, ip: d.address.address));
            }
          }, onDone: () => c.close());
        } catch (e) {
          c.addError(e);
          await c.close();
        }
      },
      onCancel: () {
        socket?.close();
        socket = null;
      },
    );
    return c.stream;
  }
}
