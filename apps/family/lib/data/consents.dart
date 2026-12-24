import 'package:mudarris_api/mudarris_api.dart';

import 'keyring_store.dart';

/// A child with one teacher whose guardian has not agreed yet to his data being kept.
class ConsentDue {
  const ConsentDue(this.entry, this.ask);

  final KeyEntry entry;
  final ConsentAsk ask;
}

/// The guardian's consent, asked once each time the app runs (and for a code added meanwhile). The text is the platform's, the
/// same for every teacher, so one page takes the yes for all of them. Nothing waits for it.
class Consents {
  Consents({required FamilyApi api, required KeyringStore keyring})
    : _api = api,
      _keyring = keyring;

  final FamilyApi _api;
  final KeyringStore _keyring;

  /// The keys asked about in this run: «مش دلوقتي» holds until the app is opened again.
  final _seen = <String>{};

  /// Who still has to answer. Empty offline, for students' keys, and while the platform asks nobody.
  Future<List<ConsentDue>> due() async {
    final out = <ConsentDue>[];
    for (final e in await _keyring.entries()) {
      if (e.scope != FamilyScope.parent || _seen.contains(e.entryId)) continue;
      try {
        final ask = await _ask(e);
        _seen.add(e.entryId);
        // One switch for the whole platform.
        if (ask == null) return const [];
        // Who took his consent back told the teacher so: he is not asked again here.
        if (ask.state.status == ConsentStatus.none) out.add(ConsentDue(e, ask));
      } on Object {
        // Offline, or a key that is gone: the pages say so. It is asked for the next time.
      }
    }
    return out;
  }

  Future<ConsentAsk?> _ask(KeyEntry e) async {
    final token = await _keyring.token(e.entryId);
    return token == null ? null : _api.consent(token);
  }

  /// Says yes for each of [all]; returns those that did not go through, with the text as it is now.
  Future<({List<ConsentDue> left, Object? error})> give(
    List<ConsentDue> all,
    String guardianName,
  ) async {
    final left = <ConsentDue>[];
    Object? error;
    for (final d in all) {
      try {
        final token = await _keyring.token(d.entry.entryId);
        if (token == null) continue;
        await _api.giveConsent(
          token,
          version: d.ask.version,
          guardianName: guardianName,
        );
      } on ApiException catch (e) {
        // The key is gone, or belongs to the student by now: there is nobody to ask.
        if (e.status == 401 || e.status == 403) continue;
        error = e;
        final now = e.code == 'consent_changed'
            ? await _ask(d.entry).onError((_, _) => d.ask)
            : d.ask;
        if (now != null) left.add(ConsentDue(d.entry, now));
      } on Object catch (e) {
        error = e;
        left.add(d);
      }
    }
    return (left: left, error: left.isEmpty ? null : error);
  }
}
