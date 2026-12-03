import 'dart:io';

/// One IPv4 address of this phone, as `NetworkInterface` reports it.
typedef LanAddress = ({String interfaceName, String address});

bool _isPrivate(String a) {
  final p = a.split('.').map(int.tryParse).toList();
  if (p.length != 4 || p.any((x) => x == null)) return false;
  final o1 = p[0]!;
  final o2 = p[1]!;
  return o1 == 10 ||
      (o1 == 192 && o2 == 168) ||
      (o1 == 172 && o2 >= 16 && o2 <= 31);
}

/// The address students should type: a private IPv4 (never loopback or
/// link-local), the Android hotspot range (`192.168.43.x`) first, then the other
/// `192.168`, `172.16`-`31` and `10` ranges. Null when there is none.
String? pickStudentIp(Iterable<LanAddress> all) {
  int rank(String a) {
    if (a.startsWith('192.168.43.')) return 0;
    if (a.startsWith('192.168.')) return 1;
    if (a.startsWith('172.')) return 2;
    return 3;
  }

  final usable = [
    for (final x in all)
      if (_isPrivate(x.address)) x.address,
  ]..sort((a, b) => rank(a).compareTo(rank(b)));
  return usable.isEmpty ? null : usable.first;
}

/// This phone's hotspot / Wi-Fi IPv4 (see [pickStudentIp]).
Future<String?> findStudentIp() async {
  final interfaces = await NetworkInterface.list(
    type: InternetAddressType.IPv4,
    includeLoopback: false,
  );
  return pickStudentIp([
    for (final i in interfaces)
      for (final a in i.addresses) (interfaceName: i.name, address: a.address),
  ]);
}
