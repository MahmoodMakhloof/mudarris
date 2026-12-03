import 'package:flutter/foundation.dart';

import 'db.dart';

/// The one-time «يرجى إعادة مسح الأكواد» notice after an unreadable database
/// was replaced (P4-15e). Shown when the open result says so or the `prefs`
/// flag set by `db.dart` is still there; the flag is cleared as soon as the
/// notice is taken, so it appears once.
class RecoveryNotice {
  RecoveryNotice(this._result);

  final FamilyDbResult _result;
  var _taken = false;

  final ValueNotifier<bool> visible = ValueNotifier<bool>(false);

  Future<void> init() async {
    if (_taken) return;
    final flagged = await readRecoveryFlag(_result.db);
    if (!_result.recoveredFromUnreadable && !flagged) return;
    _taken = true;
    await clearRecoveryFlag(_result.db);
    visible.value = true;
  }

  void dismiss() => visible.value = false;
}
