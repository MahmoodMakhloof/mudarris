import 'dart:async';

import '../data/family_read_repository.dart';

/// P4-15d for one family screen: a body that does not decode may mean the code
/// was re-issued with the other scope. Ask [recheck] (the shell's `/family/me`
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

  /// Arms the follow-up when [c] is a decode failure with nothing to show; data
  /// re-arms it for the next failure.
  bool arm(Cached<Object> c) {
    if (c.data != null) {
      _done = false;
      return false;
    }
    if (c.error?.kind == FamilyReadErrorKind.decode && !_done) {
      _done = true;
      rechecking = true;
      return true;
    }
    return false;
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
