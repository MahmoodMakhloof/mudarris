import 'dart:async';
import 'dart:convert';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../sync/outbox.dart';
import 'profile_specs.dart';

export 'profile_specs.dart' show profileSpecs;

/// The teacher's profile and links: reads the local feed tables, writes through the
/// outbox (`profile.patch`, `teacher_link.*`), and sets the public slug over REST.
class ProfileRepository {
  /// [changes] fires after a feed page was applied (so [watch] re-reads); the
  /// repository's own writes notify by themselves. [api] is needed only by [setSlug].
  ProfileRepository({
    required Database db,
    required Outbox outbox,
    ProfileApi? api,
    Stream<void>? changes,
  }) : _db = db,
       _outbox = outbox,
       _api = api,
       _external = changes;

  final Database _db;
  final Outbox _outbox;
  final ProfileApi? _api;
  final Stream<void>? _external;
  final _ticks = StreamController<void>.broadcast(sync: true);

  Future<TeacherProfileRow?> _read() async {
    final rows = await _db.query('teacher_profiles', limit: 1);
    if (rows.isEmpty) return null;
    final data = (jsonDecode(rows.first['data']! as String) as Map)
        .cast<String, dynamic>();
    return TeacherProfileRow.fromJson({'id': rows.first['id'], ...data});
  }

  /// The current profile (null before the first pull), then every change.
  Stream<TeacherProfileRow?> watch() {
    late StreamController<TeacherProfileRow?> out;
    StreamSubscription<void>? own;
    StreamSubscription<void>? ext;
    String? last;
    var first = true;
    Future<void> emit() async {
      final p = await _read();
      if (out.isClosed) return;
      final key = p == null ? null : jsonEncode(p.raw);
      if (!first && key == last) return;
      first = false;
      last = key;
      out.add(p);
    }

    out = StreamController<TeacherProfileRow?>(
      onListen: () {
        own = _ticks.stream.listen((_) => emit());
        ext = _external?.listen((_) => emit());
        emit();
      },
      onCancel: () async {
        await own?.cancel();
        await ext?.cancel();
      },
    );
    return out.stream;
  }

  /// Enqueues `profile.patch` with [fields] flat (`billingMode`, `billDay`, ... as the
  /// contract asks). Throws [ArgumentError] for a field the strict schema refuses.
  Future<void> patch(Map<String, dynamic> fields) async {
    if (fields.isEmpty) {
      throw ArgumentError.value(fields, 'fields', 'at least one field');
    }
    final clean = <String, dynamic>{};
    for (final e in fields.entries) {
      if (!kProfilePatchFields.contains(e.key)) {
        throw ArgumentError.value(e.key, 'fields', 'not a profile.patch field');
      }
      clean[e.key] = switch (e.key) {
        'contactPhone' => _phone(e.value),
        'siblingDiscountPercent' => _percent(e.value),
        _ => e.value,
      };
    }
    await _outbox.enqueue('profile.patch', {'fields': clean});
    _ticks.add(null);
  }

  Future<void> setLink(String platform, String url, {int? sortOrder}) async {
    _checkPlatform(platform);
    final u = url.trim();
    final uri = Uri.tryParse(u);
    if (!RegExp(r'^https://', caseSensitive: false).hasMatch(u) ||
        uri == null ||
        uri.host.isEmpty ||
        u.length > 500) {
      throw ArgumentError.value(url, 'url', 'must be an https:// URL');
    }
    await _outbox.enqueue('teacher_link.set', {
      'platform': platform,
      'url': u,
      'sortOrder': ?sortOrder,
    });
    _ticks.add(null);
  }

  Future<void> deleteLink(String platform) async {
    _checkPlatform(platform);
    await _outbox.enqueue('teacher_link.delete', {'platform': platform});
    _ticks.add(null);
  }

  /// `PUT /profile/slug` (online only). Throws [ApiException] `slug_taken` (409) or
  /// `validation_failed` (400, reserved or malformed).
  Future<String> setSlug(String slug) {
    final api = _api;
    if (api == null) throw StateError('ProfileRepository has no ProfileApi');
    return api.setSlug(slug.trim().toLowerCase());
  }

  static void _checkPlatform(String platform) {
    final ok = LinkPlatform.values.any(
      (p) => p != LinkPlatform.unknown && p.wire == platform,
    );
    if (!ok) throw ArgumentError.value(platform, 'platform', 'unknown');
  }

  static String? _phone(Object? v) {
    if (v == null) return null;
    final s = (v as String).trim();
    if (s.isEmpty) return null;
    final p = canonicalPhone(s);
    if (p == null) {
      throw ArgumentError.value(v, 'contactPhone', 'not an Egyptian mobile');
    }
    return p;
  }

  /// A JSON number 0..100 with at most 2 decimals (ledger P3-11).
  static num _percent(Object? v) {
    final String text;
    if (v is num) {
      text = v.toString();
    } else if (v is String) {
      text = normalizeDigits(v).trim().replaceAll(RegExp('[٫،,]'), '.');
    } else {
      throw ArgumentError.value(v, 'siblingDiscountPercent');
    }
    if (!RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(text)) {
      throw ArgumentError.value(v, 'siblingDiscountPercent', 'at most 2 decimals');
    }
    final n = num.parse(text);
    if (n < 0 || n > 100) {
      throw ArgumentError.value(v, 'siblingDiscountPercent', 'must be 0..100');
    }
    return n;
  }
}
