import 'family_json.dart';

class LanTicket {
  LanTicket.fromJson(Map<String, dynamic> j)
    : version = (j['version'] as num).toInt(),
      ticket = j['ticket'] as String;
  final int version;

  /// 64 hex chars: a per-student derived key. Never log it, never send it to the LAN server.
  final String ticket;

  @override
  String toString() => 'LanTicket(v$version)';
}

class LanChallenge {
  LanChallenge.fromJson(Map<String, dynamic> j)
    : version = (j['version'] as num).toInt(),
      nonce = j['nonce'] as String,
      proof = j['proof'] as String;
  final int version;
  final String nonce;
  final String proof;

  @override
  String toString() => 'LanChallenge(v$version)';
}

/// `GET /family/exam-lan/credentials` (no-store, no ETag).
class LanCredentials {
  LanCredentials.fromJson(Map<String, dynamic> j)
    : tenantId = j['tenantId'] as String,
      studentId = j['studentId'] as String,
      tickets = mapList(j['tickets'], LanTicket.fromJson),
      challenges = mapList(j['challenges'], LanChallenge.fromJson);
  final String tenantId;
  final String studentId;
  final List<LanTicket> tickets;
  final List<LanChallenge> challenges;
}
