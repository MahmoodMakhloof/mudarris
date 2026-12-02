// In-memory SecureKv for host tests. Records every operation in order so tests
// can assert write ordering (e.g. refresh token persisted before the access token
// is handed out).
import 'dart:async';

import 'package:mudarris_teacher/data/secure/secure_kv.dart';

class MemoryKv implements SecureKv {
  final Map<String, String> values = {};

  /// `write <key>`, `delete <key>` in call order (reads are not logged).
  final List<String> log = [];

  /// When set, every write waits for this before it lands.
  Completer<void>? writeGate;

  /// Reads of these keys throw (a transient secure-storage error).
  final Set<String> failReads = {};

  @override
  Future<String?> read(String key) async {
    if (failReads.contains(key)) throw StateError('read failed: $key');
    return values[key];
  }

  @override
  Future<void> write(String key, String value) async {
    final gate = writeGate;
    if (gate != null) await gate.future;
    values[key] = value;
    log.add('write $key');
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
    log.add('delete $key');
  }
}
