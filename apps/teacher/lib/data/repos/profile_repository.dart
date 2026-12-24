import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../db/tables.dart';
import '../sync/outbox.dart';
import 'profile_specs.dart';

export 'profile_specs.dart' show profileSpecs;

/// What the settings and onboarding screens need from the profile layer; widget
/// tests fake it (a database-backed widget test would hang on sqflite_ffi).
abstract interface class ProfileAccess {
  Stream<TeacherProfileRow?> watch();
  Stream<List<TeacherLinkRow>> watchLinks();
  Future<void> patch(Map<String, dynamic> fields);
  Future<void> setLink(String platform, String url, {int? sortOrder});
  Future<void> deleteLink(String platform);

  /// The public slug, from `GET /profile` (online only); null when unset.
  Future<String?> currentSlug();

  /// The public slug as this phone last heard it: his page can be sent without the net. Null when it never heard one.
  Future<String?> knownSlug();
  Future<String> setSlug(String slug);

  /// The logo or the cover of his page, as everybody sees it. Null without one, and without the net.
  Future<Uint8List?> media(PageMedia kind);

  /// Online: puts the picture in place of the one before.
  Future<void> setMedia(PageMedia kind, Uint8List bytes, String contentType);
  Future<void> removeMedia(PageMedia kind);
}

/// The teacher's profile and links: reads the local feed tables, writes through the
/// outbox (`profile.patch`, `teacher_link.*`), and sets the public slug over REST.
class ProfileRepository implements ProfileAccess {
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

  Future<List<TeacherLinkRow>> _readLinks() async {
    final rows = await _db.query('teacher_links', orderBy: 'id');
    final links = [
      for (final r in rows)
        TeacherLinkRow.fromJson({
          'id': r['id'],
          ...(jsonDecode(r['data']! as String) as Map).cast<String, dynamic>(),
        }),
    ];
    links.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    return links;
  }

  /// The links, then again after every change (own writes or a feed page).
  @override
  Stream<List<TeacherLinkRow>> watchLinks() {
    late StreamController<List<TeacherLinkRow>> out;
    StreamSubscription<void>? own;
    StreamSubscription<void>? ext;
    String? last;
    Future<void> emit() async {
      final l = await _readLinks();
      if (out.isClosed) return;
      final key = jsonEncode([for (final x in l) x.raw]);
      if (key == last) return;
      last = key;
      out.add(l);
    }

    out = StreamController<List<TeacherLinkRow>>(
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

  static const _slugKey = 'public_slug';

  ProfileApi get _online =>
      _api ?? (throw StateError('ProfileRepository has no ProfileApi'));

  @override
  Future<String?> currentSlug() async {
    final slug = (await _online.get()).slug;
    await _keepSlug(slug);
    return slug;
  }

  @override
  Future<String?> knownSlug() async {
    final rows = await _db.query(
      LocalTables.localPrefs,
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [_slugKey],
    );
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  Future<void> _keepSlug(String? slug) => slug == null
      ? _db.delete(
          LocalTables.localPrefs,
          where: 'key = ?',
          whereArgs: [_slugKey],
        )
      : _db.insert(LocalTables.localPrefs, {
          'key': _slugKey,
          'value': slug,
        }, conflictAlgorithm: ConflictAlgorithm.replace);

  /// The pictures already fetched or sent, each under its version.
  final _pictures = <PageMedia, (String, Uint8List)>{};

  static String _versionKey(PageMedia kind) => '${kind.name}Version';

  @override
  Future<Uint8List?> media(PageMedia kind) async {
    final version = (await _read())?.raw[_versionKey(kind)] as String?;
    if (version == null) return null;
    if (_pictures[kind] case (final v, final bytes) when v == version) {
      return bytes;
    }
    try {
      final slug = await knownSlug() ?? await currentSlug();
      if (slug == null) return null;
      final bytes = await _online.publicMedia(slug, kind, version);
      if (bytes != null) _pictures[kind] = (version, bytes);
      return bytes;
    } on Object {
      return null;
    }
  }

  @override
  Future<void> setMedia(
    PageMedia kind,
    Uint8List bytes,
    String contentType,
  ) async {
    final version = await _online.uploadMedia(kind, bytes, contentType);
    _pictures[kind] = (version, bytes);
    await _setVersion(kind, version);
  }

  @override
  Future<void> removeMedia(PageMedia kind) async {
    await _online.removeMedia(kind);
    _pictures.remove(kind);
    await _setVersion(kind, null);
  }

  /// The feed says the same with its next page; until then the page here must not show the picture before.
  Future<void> _setVersion(PageMedia kind, String? version) async {
    await _db.transaction((tx) async {
      final rows = await tx.query('teacher_profiles', limit: 1);
      if (rows.isEmpty) return;
      final data = (jsonDecode(rows.first['data']! as String) as Map)
          .cast<String, dynamic>();
      data[_versionKey(kind)] = version;
      await tx.update(
        'teacher_profiles',
        {'data': jsonEncode(data)},
        where: 'id = ?',
        whereArgs: [rows.first['id']],
      );
    });
    _ticks.add(null);
  }

  /// The current profile (null before the first pull), then every change.
  @override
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
  @override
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
        'contactPhone' || 'payWallet' => _phone(e.value, e.key),
        'payInstapay' => _instapay(e.value),
        'siblingDiscountPercent' => _percent(e.value),
        _ => e.value,
      };
    }
    await _outbox.enqueue('profile.patch', {'fields': clean});
    _ticks.add(null);
  }

  @override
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

  @override
  Future<void> deleteLink(String platform) async {
    _checkPlatform(platform);
    await _outbox.enqueue('teacher_link.delete', {'platform': platform});
    _ticks.add(null);
  }

  /// `PUT /profile/slug` (online only). Throws [ApiException] `slug_taken` (409) or
  /// `validation_failed` (400, reserved or malformed).
  @override
  Future<String> setSlug(String slug) async {
    final saved = await _online.setSlug(slug.trim().toLowerCase());
    await _keepSlug(saved);
    return saved;
  }

  static void _checkPlatform(String platform) {
    final ok = LinkPlatform.values.any(
      (p) => p != LinkPlatform.unknown && p.wire == platform,
    );
    if (!ok) throw ArgumentError.value(platform, 'platform', 'unknown');
  }

  static String? _phone(Object? v, String field) {
    if (v == null) return null;
    final s = (v as String).trim();
    if (s.isEmpty) return null;
    final p = canonicalPhone(s);
    if (p == null) {
      throw ArgumentError.value(v, field, 'not an Egyptian mobile');
    }
    return p;
  }

  static String? _instapay(Object? v) {
    if (v == null || (v as String).trim().isEmpty) return null;
    return canonicalInstapay(v) ??
        (throw ArgumentError.value(
          v,
          'payInstapay',
          'not an InstaPay address',
        ));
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
      throw ArgumentError.value(
        v,
        'siblingDiscountPercent',
        'at most 2 decimals',
      );
    }
    final n = num.parse(text);
    if (n < 0 || n > 100) {
      throw ArgumentError.value(v, 'siblingDiscountPercent', 'must be 0..100');
    }
    return n;
  }
}
