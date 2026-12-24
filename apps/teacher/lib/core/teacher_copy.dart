import 'package:mudarris_api/mudarris_api.dart';

import '../features/money/pay_to.dart';

/// Gendered copy for the teacher's own title (ledger P3-2). This file is the only
/// place the honorific strings exist; the no-legacy-copy guard allow-lists it.
class TeacherCopy {
  TeacherCopy(this._profile);

  final TeacherProfileRow _profile;

  Honorific get _honorific {
    final h = _profile.honorific;
    if (h != Honorific.unknown) return h;
    // A newer server honorific this build cannot read: fall back on the gender.
    return _profile.gender == Gender.female
        ? Honorific.ustaza
        : Honorific.ustaz;
  }

  /// Whether verbs about the teacher take the feminine («المس وافقت»).
  bool get she =>
      _honorific == Honorific.miss || _honorific == Honorific.ustaza;

  /// `مستر`, `أستاذ`, `مس` or `أستاذة`.
  String get title => switch (_honorific) {
    Honorific.mister => 'مستر',
    Honorific.ustaz || Honorific.unknown => 'أستاذ',
    Honorific.miss => 'مس',
    Honorific.ustaza => 'أستاذة',
  };

  /// The title followed by the display name.
  String get titleWithName => '$title ${_profile.displayName}';

  /// Where he takes transfers; empty when he named nothing.
  String get payTo =>
      payToAr(wallet: _profile.payWallet, instapay: _profile.payInstapay);

  /// The definite form: `المستر`, `الأستاذ`, `المس`, `الأستاذة`.
  String get the => switch (_honorific) {
    Honorific.mister => 'المستر',
    Honorific.ustaz || Honorific.unknown => 'الأستاذ',
    Honorific.miss => 'المس',
    Honorific.ustaza => 'الأستاذة',
  };
}
