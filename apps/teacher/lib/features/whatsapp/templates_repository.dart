import 'dart:async';
import 'dart:convert';

import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../data/db/tables.dart';

enum TemplateKind {
  paymentReminder('payment_reminder'),
  absence('absence'),
  homework('homework'),
  examResult('exam_result'),
  followUp('follow_up'),
  monthReport('month_report'),
  registration('registration'),
  custom('custom');

  const TemplateKind(this.wire);
  final String wire;

  static TemplateKind decode(Object? v) =>
      values.firstWhere((k) => k.wire == v, orElse: () => TemplateKind.custom);
}

class WhatsAppTemplate {
  const WhatsAppTemplate({
    required this.id,
    required this.kind,
    required this.title,
    required this.body,
  });

  final String id;
  final TemplateKind kind;
  final String title;
  final String body;

  /// A seeded default: it can be edited and reset, never deleted.
  bool get builtin => kind != TemplateKind.custom;

  WhatsAppTemplate copyWith({String? title, String? body}) => WhatsAppTemplate(
    id: id,
    kind: kind,
    title: title ?? this.title,
    body: body ?? this.body,
  );
}

class TemplateInputError implements Exception {
  const TemplateInputError(this.messageAr);
  final String messageAr;
}

/// The built-in texts (Egyptian Arabic, no teacher or centre names), short, and worded so that they are right for a son and
/// a daughter without «الطالب/ـة». An optional fact sits on a line of its own with its label, so it disappears when unknown.
const kDefaultTemplates = <TemplateKind, ({String title, String body})>{
  TemplateKind.paymentReminder: (
    title: 'تذكير بالمصروفات',
    body:
        'أهلًا بحضرتك،\n'
        'ده تذكير بمصروفات {اسم_الطالب}.\n'
        'الشهر: {الشهر}\n'
        'المجموعة: {المجموعة}\n'
        'المبلغ المتبقي: {المتبقي}\n'
        'منه: {إضافي}\n'
        'للتحويل: {التحويل}\n'
        'شكرًا لحضرتك.\n'
        '{المدرس}',
  ),
  TemplateKind.absence: (
    title: 'إشعار غياب',
    body:
        'أهلًا بحضرتك،\n'
        'بنبلّغ حضرتك بغياب {اسم_الطالب} عن الحصة.\n'
        'المجموعة: {المجموعة}\n'
        'يا ريت تطمّنونا.\n'
        '{المدرس}',
  ),
  TemplateKind.homework: (
    title: 'واجب ماتعملش',
    body:
        'أهلًا بحضرتك،\n'
        'واجب {اسم_الطالب} ماتعملش.\n'
        'المجموعة: {المجموعة}\n'
        'الواجب: {الواجب}\n'
        'محتاجين متابعة حضرتك في البيت.\n'
        '{المدرس}',
  ),
  TemplateKind.examResult: (
    title: 'نتيجة امتحان',
    body:
        'أهلًا بحضرتك،\n'
        'نتيجة {اسم_الطالب}\n'
        'الامتحان: {الامتحان}\n'
        'الدرجة: {الدرجة}\n'
        '{المدرس}',
  ),
  TemplateKind.followUp: (
    title: 'متابعة طالب',
    body:
        'أهلًا بحضرتك،\n'
        'حابين نطمّن مع حضرتك على {اسم_الطالب}:\n{المتابعة}\n'
        'محتاجين نتابع سوا، وتحت أمر حضرتك في أي وقت.\n'
        '{المدرس}',
  ),
  TemplateKind.monthReport: (
    title: 'تقرير الشهر',
    body:
        'أهلًا بحضرتك،\n'
        'تقرير {اسم_الطالب} عن {الشهر}\n'
        'الحضور: {الحضور}\n'
        'الواجب: {الواجب}\n'
        'الامتحانات:\n{الامتحانات}\n'
        'المتبقي من المصروفات: {المتبقي}\n'
        '{المدرس}',
  ),
  TemplateKind.registration: (
    title: 'رد على طلب تسجيل',
    body:
        'أهلًا بحضرتك،\n'
        'وصلنا طلب تسجيل {اسم_الطالب}.\n'
        'المجموعة: {المجموعة}\n'
        'الميعاد: {الميعاد}\n'
        'محتاجين نأكد مع حضرتك الميعاد وأول حصة.\n'
        '{المدرس}',
  ),
};

/// Which texts a phone already has: `1` is the first three, each later number added its own.
const _seededKey = 'whatsapp_templates_seeded';
const _seededNow = 4;
const _seededSince = {
  TemplateKind.followUp: 2,
  TemplateKind.monthReport: 2,
  TemplateKind.homework: 3,
  TemplateKind.registration: 4,
};
const _maxBody = 1000;
const _sentPrefix = 'whatsapp_sent:';

/// Rounds older than this are forgotten; the codes are sent once and a card is printed once, so those records stay.
const _sentKept = Duration(days: 45);
const _keptRounds = {'codes', 'cards'};

/// What the templates page and the send sheet need; widget tests fake it.
abstract interface class TemplatesAccess {
  Stream<List<WhatsAppTemplate>> watch();
  Future<List<WhatsAppTemplate>> list();
  Future<WhatsAppTemplate> create({
    required String title,
    required String body,
  });
  Future<void> save(WhatsAppTemplate template);
  Future<void> delete(String id);

  /// Restores a built-in template's original text.
  Future<void> reset(String id);

  /// Who was already written to in the round named [round], and the text typed for it.
  Future<SentRound> sentIn(String round);

  /// Records that WhatsApp was opened for [studentId] in [round]. A [text] typed for this round is kept with it, so it
  /// is still there if the phone closes the app behind WhatsApp.
  Future<void> markSent(String round, String studentId, {String? text});

  /// The same for many at once, or its undoing with [sent] false.
  Future<void> markAllSent(
    String round,
    Iterable<String> studentIds, {
    bool sent = true,
  });

  /// Starts [round] over: a second message on the same day.
  Future<void> forgetRound(String round);
}

typedef SentRound = ({Set<String> ids, String? text});

/// Device-local templates in `whatsapp_templates(id, data)`; never synced in v1
/// (Later L6). The three defaults are seeded once per database.
class TemplatesRepository implements TemplatesAccess {
  TemplatesRepository({required Database db, String Function()? newId})
    : _db = db,
      _newId = newId ?? _timeId;

  final Database _db;
  final String Function() _newId;
  final _ticks = StreamController<void>.broadcast(sync: true);
  Future<void>? _seeding;

  static String _timeId() =>
      'custom-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';

  static String _defaultId(TemplateKind k) => 'default-${k.wire}';

  /// Idempotent: guarded by a number in `local_prefs` (so a deliberately removed row
  /// never returns, and a phone from before a new text gets that one alone) and
  /// `INSERT OR IGNORE` on the fixed default ids.
  Future<void> _ensureSeeded() => _seeding ??= _seed().catchError((Object e) {
    // A failed seeding is not cached: the next call tries again.
    _seeding = null;
    throw e;
  });

  Future<void> _seed() => _db.transaction((tx) async {
    final flag = await tx.query(
      LocalTables.localPrefs,
      where: 'key = ?',
      whereArgs: [_seededKey],
    );
    final had = flag.isEmpty
        ? 0
        : int.tryParse('${flag.first['value']}') ?? _seededNow;
    if (had >= _seededNow) return;
    for (final e in kDefaultTemplates.entries) {
      if ((_seededSince[e.key] ?? 1) <= had) continue;
      await tx.insert(LocalTables.whatsappTemplates, {
        'id': _defaultId(e.key),
        'data': jsonEncode({
          'kind': e.key.wire,
          'title': e.value.title,
          'body': e.value.body,
          'order': e.key.index,
        }),
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    await tx.insert(LocalTables.localPrefs, {
      'key': _seededKey,
      'value': '$_seededNow',
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  });

  WhatsAppTemplate _decode(Map<String, Object?> r) {
    final d = (jsonDecode(r['data']! as String) as Map).cast<String, dynamic>();
    return WhatsAppTemplate(
      id: r['id']! as String,
      kind: TemplateKind.decode(d['kind']),
      title: (d['title'] as String?) ?? '',
      body: (d['body'] as String?) ?? '',
    );
  }

  @override
  Future<List<WhatsAppTemplate>> list() async {
    await _ensureSeeded();
    final rows = await _db.query(LocalTables.whatsappTemplates);
    final list = [for (final r in rows) _decode(r)];
    // Built-ins first in their fixed order, then custom ones by id (creation).
    list.sort((a, b) {
      if (a.builtin != b.builtin) return a.builtin ? -1 : 1;
      return a.builtin
          ? a.kind.index.compareTo(b.kind.index)
          : a.id.compareTo(b.id);
    });
    return list;
  }

  @override
  Stream<List<WhatsAppTemplate>> watch() {
    late StreamController<List<WhatsAppTemplate>> out;
    StreamSubscription<void>? sub;
    Future<void> emit() async {
      try {
        final v = await list();
        if (!out.isClosed) out.add(v);
      } on Object catch (e) {
        if (!out.isClosed) out.addError(e);
      }
    }

    out = StreamController<List<WhatsAppTemplate>>(
      onListen: () {
        sub = _ticks.stream.listen((_) => emit());
        emit();
      },
      onCancel: () async {
        await sub?.cancel();
      },
    );
    return out.stream;
  }

  String _checkBody(String body) {
    final b = body.trim();
    if (b.isEmpty) throw const TemplateInputError('اكتب نص الرسالة.');
    if (b.length > _maxBody) {
      throw const TemplateInputError('نص الرسالة طويل. اختصره.');
    }
    return b;
  }

  @override
  Future<WhatsAppTemplate> create({
    required String title,
    required String body,
  }) async {
    await _ensureSeeded();
    final t = title.trim();
    if (t.isEmpty) throw const TemplateInputError('اكتب اسم الرسالة.');
    final template = WhatsAppTemplate(
      id: _newId(),
      kind: TemplateKind.custom,
      title: t,
      body: _checkBody(body),
    );
    await _write(template);
    return template;
  }

  Future<void> _write(WhatsAppTemplate t) async {
    await _db.insert(LocalTables.whatsappTemplates, {
      'id': t.id,
      'data': jsonEncode({
        'kind': t.kind.wire,
        'title': t.title,
        'body': t.body,
        'order': t.kind.index,
      }),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    _ticks.add(null);
  }

  @override
  Future<void> save(WhatsAppTemplate template) async {
    await _ensureSeeded();
    final title = template.title.trim();
    if (template.kind == TemplateKind.custom && title.isEmpty) {
      throw const TemplateInputError('اكتب اسم الرسالة.');
    }
    await _write(
      WhatsAppTemplate(
        id: template.id,
        kind: template.kind,
        title: title.isEmpty ? template.title : title,
        body: _checkBody(template.body),
      ),
    );
  }

  @override
  Future<void> delete(String id) async {
    await _ensureSeeded();
    final rows = await _db.query(
      LocalTables.whatsappTemplates,
      where: 'id = ?',
      whereArgs: [id],
    );
    if (rows.isEmpty || _decode(rows.first).builtin) return;
    await _db.delete(
      LocalTables.whatsappTemplates,
      where: 'id = ?',
      whereArgs: [id],
    );
    _ticks.add(null);
  }

  @override
  Future<void> reset(String id) async {
    await _ensureSeeded();
    final rows = await _db.query(
      LocalTables.whatsappTemplates,
      where: 'id = ?',
      whereArgs: [id],
    );
    if (rows.isEmpty) return;
    final t = _decode(rows.first);
    final d = kDefaultTemplates[t.kind];
    if (d == null) return;
    await _write(t.copyWith(title: d.title, body: d.body));
  }

  static SentRound _sentRound(Object? value) {
    final j = jsonDecode(value! as String) as Map;
    return (
      ids: {...(j['ids'] as List).cast<String>()},
      text: j['text'] as String?,
    );
  }

  @override
  Future<SentRound> sentIn(String round) async {
    final rows = await _db.query(
      LocalTables.localPrefs,
      columns: ['value'],
      where: 'key = ?',
      whereArgs: ['$_sentPrefix$round'],
    );
    return rows.isEmpty
        ? (ids: <String>{}, text: null)
        : _sentRound(rows.first['value']);
  }

  @override
  Future<void> forgetRound(String round) => _db.delete(
    LocalTables.localPrefs,
    where: 'key = ?',
    whereArgs: ['$_sentPrefix$round'],
  );

  @override
  Future<void> markSent(String round, String studentId, {String? text}) =>
      _mark(round, add: [studentId], text: text);

  @override
  Future<void> markAllSent(
    String round,
    Iterable<String> studentIds, {
    bool sent = true,
  }) => sent ? _mark(round, add: studentIds) : _mark(round, remove: studentIds);

  Future<void> _mark(
    String round, {
    Iterable<String> add = const [],
    Iterable<String> remove = const [],
    String? text,
  }) => _db.transaction((tx) async {
    final now = DateTime.now().toUtc();
    final rows = await tx.query(
      LocalTables.localPrefs,
      columns: ['key', 'value'],
      where: 'key LIKE ?',
      whereArgs: ['$_sentPrefix%'],
    );
    var ids = <String>{};
    for (final r in rows) {
      final name = (r['key']! as String).substring(_sentPrefix.length);
      if (name == round) {
        ids = _sentRound(r['value']).ids;
        continue;
      }
      if (_keptRounds.contains(name)) continue;
      final at = DateTime.tryParse(
        '${(jsonDecode(r['value']! as String) as Map)['at']}',
      );
      if (at == null || now.difference(at) > _sentKept) {
        await tx.delete(
          LocalTables.localPrefs,
          where: 'key = ?',
          whereArgs: [r['key']],
        );
      }
    }
    await tx.insert(LocalTables.localPrefs, {
      'key': '$_sentPrefix$round',
      'value': jsonEncode({
        'at': now.toIso8601String(),
        'ids': [
          ...ids
            ..addAll(add)
            ..removeAll(remove),
        ],
        'text': ?text,
      }),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  });
}
