import 'dart:async';

import '../data/family_read_repository.dart';

/// P4-15d / P4-403 for one family screen: a body that does not decode, or a
/// `403`, may mean the code was re-issued with the other scope. Ask [recheck] (the shell's `/family/me`
/// follow-up) once, and if the scope changed fetch the screen again. The key is
/// never dropped here, and a throwing recheck counts as "unchanged" (the screen
/// then shows its failed state).
///
/// Usage: call [arm] with every cache event BEFORE emitting state (it sets
/// [rechecking] so no failed frame shows first), emit, then if it returned true
/// call [run].
class DecodeRecheck {
  DecodeRecheck({
    required FamilyReadRepository reads,
    required String entryId,
    required Future<bool> Function(String entryId) recheck,
  }) : _reads = reads,
       _entryId = entryId,
       _recheck = recheck;

  final FamilyReadRepository _reads;
  final String _entryId;
  final Future<bool> Function(String entryId) _recheck;
  bool _done = false;

  /// A scope re-check is in flight.
  bool rechecking = false;

  /// Arms the follow-up when [c] is a decode failure with nothing to show, or
  /// a `403` from the route (P4-403: a code re-issued with the other scope is
  /// refused by scope-gated routes). Bounded to one attempt per failure: a
  /// healthy body re-arms it. Never drops the key.
  bool arm(Cached<Object> c) {
    final e = c.error;
    final decode = c.data == null && e?.kind == FamilyReadErrorKind.decode;
    final refused =
        e?.kind == FamilyReadErrorKind.forbidden && e?.status == 403;
    if (!decode && !refused) {
      if (c.data != null) _done = false;
      return false;
    }
    if (_done) return false;
    _done = true;
    rechecking = true;
    return true;
  }

  /// Re-checks the scope; [onSettled] runs when the re-check ended without a
  /// scope change (the caller re-emits). On a change the cache of the entry was
  /// cleared with the scope, so [path] is fetched now.
  Future<void> run(
    String path,
    void Function() onSettled, {
    Map<String, String>? query,
  }) async {
    var changed = false;
    try {
      changed = await _recheck(_entryId);
    } on Object {
      changed = false;
    } finally {
      rechecking = false;
    }
    if (!changed) {
      onSettled();
      return;
    }
    try {
      await _reads.refresh(_entryId, path, query: query, force: true);
    } on Object {
      // Surfaced through the watch.
    }
  }
}
