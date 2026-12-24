import 'dart:async';

import 'package:mudarris_teacher/features/whatsapp/templates_repository.dart';

/// An in-memory [TemplatesAccess] seeded with the three built-ins.
class FakeTemplatesAccess implements TemplatesAccess {
  FakeTemplatesAccess() {
    for (final e in kDefaultTemplates.entries) {
      items.add(
        WhatsAppTemplate(
          id: 'default-${e.key.wire}',
          kind: e.key,
          title: e.value.title,
          body: e.value.body,
        ),
      );
    }
  }

  final items = <WhatsAppTemplate>[];
  final _changes = StreamController<void>.broadcast(sync: true);
  var _n = 0;

  @override
  Future<List<WhatsAppTemplate>> list() async => [...items];

  @override
  Stream<List<WhatsAppTemplate>> watch() async* {
    yield [...items];
    await for (final _ in _changes.stream) {
      yield [...items];
    }
  }

  @override
  Future<WhatsAppTemplate> create({
    required String title,
    required String body,
  }) async {
    if (body.trim().isEmpty) throw const TemplateInputError('اكتب نص الرسالة.');
    final t = WhatsAppTemplate(
      id: 'c${++_n}',
      kind: TemplateKind.custom,
      title: title,
      body: body,
    );
    items.add(t);
    _changes.add(null);
    return t;
  }

  @override
  Future<void> save(WhatsAppTemplate template) async {
    final i = items.indexWhere((t) => t.id == template.id);
    if (i >= 0) items[i] = template;
    _changes.add(null);
  }

  @override
  Future<void> delete(String id) async {
    items.removeWhere((t) => t.id == id && !t.builtin);
    _changes.add(null);
  }

  @override
  Future<void> reset(String id) async {
    final i = items.indexWhere((t) => t.id == id);
    if (i < 0) return;
    final d = kDefaultTemplates[items[i].kind];
    if (d != null) items[i] = items[i].copyWith(title: d.title, body: d.body);
    _changes.add(null);
  }

  final sent = <String, Set<String>>{};
  final sentText = <String, String>{};

  @override
  Future<SentRound> sentIn(String round) async =>
      (ids: {...?sent[round]}, text: sentText[round]);

  @override
  Future<void> markSent(String round, String studentId, {String? text}) async {
    (sent[round] ??= {}).add(studentId);
    if (text != null) sentText[round] = text;
  }

  @override
  Future<void> markAllSent(
    String round,
    Iterable<String> studentIds, {
    bool sent = true,
  }) async {
    final ids = this.sent[round] ??= {};
    sent ? ids.addAll(studentIds) : ids.removeAll(studentIds);
  }

  @override
  Future<void> forgetRound(String round) async {
    sent.remove(round);
    sentText.remove(round);
  }
}
