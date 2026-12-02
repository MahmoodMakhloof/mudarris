import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:test/test.dart';

import '../support/doc_json.dart';

final base = Uri.parse('https://mudarris.online/api');

class StaticTokens implements TokenProvider {
  @override
  Future<String?> accessToken() async => 'acc-1';
  @override
  Future<String?> refreshAfter401() async => null;
}

http.Response ok(Object? body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

http.Response err(int status, String code) => http.Response(
  jsonEncode({
    'error': {'code': code, 'message': code},
  }),
  status,
  headers: {'content-type': 'application/json'},
);

SyncApi syncWith(Future<http.Response> Function(http.Request) handler) =>
    SyncApi(
      ApiClient(
        baseUrl: base,
        http: MockClient(handler),
        tokens: StaticTokens(),
      ),
    );

const c1 = '0193a1b2-0000-7000-8000-00000000c001';
const c2 = '0193a1b2-0000-7000-8000-00000000c002';
const c3 = '0193a1b2-0000-7000-8000-00000000c003';
const c4 = '0193a1b2-0000-7000-8000-00000000c004';

Command cmd(String id, [String type = 'student.patch']) => Command(
  commandId: id,
  type: type,
  payload: {
    'id': '0193a1b2-0000-7000-8000-000000000101',
    'fields': {'name': 'يوسف'},
  },
  clientTs: '2026-12-01T09:30:00+02:00',
);

void main() {
  group('Command envelope', () {
    test(
      'serialises {"commands":[{commandId,type,payload,clientTs}]}',
      () async {
        late http.Request seen;
        final api = syncWith((r) async {
          seen = r;
          return ok({
            'results': [
              {
                'commandId': c1,
                'status': 'applied',
                'entityId': '0193a1b2-0000-7000-8000-000000000101',
              },
            ],
            'seq': 9,
          });
        });
        await api.postCommands([cmd(c1)]);
        expect(seen.method, 'POST');
        expect(
          seen.url.toString(),
          'https://mudarris.online/api/sync/commands',
        );
        expect(seen.headers['authorization'], 'Bearer acc-1');
        expect(jsonDecode(utf8.decode(seen.bodyBytes)), {
          'commands': [
            {
              'commandId': c1,
              'type': 'student.patch',
              'payload': {
                'id': '0193a1b2-0000-7000-8000-000000000101',
                'fields': {'name': 'يوسف'},
              },
              'clientTs': '2026-12-01T09:30:00+02:00',
            },
          ],
        });
        // Key order on the wire is exactly the documented one.
        expect(
          utf8.decode(seen.bodyBytes),
          startsWith(
            '{"commands":[{"commandId":"$c1","type":"student.patch","payload":',
          ),
        );
      },
    );

    test('the SYNC_PROTOCOL.md envelope example round-trips', () {
      final doc = docJsonMap(
        'SYNC_PROTOCOL.md',
        '`POST /sync/commands` (HTTP 200',
      );
      final commands = (doc['commands'] as List)
          .map((c) => Command.fromJson((c as Map).cast<String, dynamic>()))
          .toList();
      expect(commands.single.type, 'student.patch');
      expect(commands.single.clientTs, '2026-12-01T09:30:00+02:00');
      expect(Command.envelope(commands), doc);
    });

    test(
      'a non-JSON payload value is still sent (payload may be any JSON value)',
      () {
        final c = Command(
          commandId: c1,
          type: 'x.y',
          payload: const [1, 'a'],
          clientTs: '2026-12-01T09:30:00Z',
        );
        expect(c.toJson()['payload'], [1, 'a']);
      },
    );

    test('1..100 commands per batch', () async {
      final api = syncWith((r) async => fail('must not send'));
      expect(() => api.postCommands(const []), throwsArgumentError);
      expect(
        () => api.postCommands([for (var i = 0; i < 101; i++) cmd(c1)]),
        throwsArgumentError,
      );
    });
  });

  group('Command results', () {
    test(
      'parse applied, rejected (unknown code stays rejected), retry, replayed and seq',
      () async {
        final api = syncWith(
          (r) async => ok({
            'results': [
              {
                'commandId': c1,
                'status': 'applied',
                'entityId': '0193a1b2-0000-7000-8000-000000000101',
                'data': {'cardCode': '7KQ2M9XB'},
              },
              {
                'commandId': c2,
                'status': 'rejected',
                'code': 'foo_bar',
                'message': 'brand new code',
                'replayed': true,
              },
              {'commandId': c3, 'status': 'retry'},
              {'commandId': c4, 'status': 'retry'},
            ],
            'seq': 1234,
          }),
        );
        final out = await api.postCommands([
          cmd(c1, 'student.create'),
          cmd(c2),
          cmd(c3),
          cmd(c4),
        ]);
        expect(out.seq, 1234);
        final [a, r, t, _] = out.results;
        expect(a.status, CommandStatus.applied);
        expect(a.entityId, '0193a1b2-0000-7000-8000-000000000101');
        expect(a.data, {'cardCode': '7KQ2M9XB'});
        expect(a.replayed, isFalse);
        expect(a.code, isNull);
        expect(r.status, CommandStatus.rejected);
        expect(r.code, 'foo_bar');
        expect(r.message, 'brand new code');
        expect(r.replayed, isTrue);
        expect(t.status, CommandStatus.retry);
        expect(t.entityId, isNull);
        expect(t.data, isNull);
      },
    );

    test(
      'an unknown status is treated as retry (never dropped from the outbox)',
      () {
        final r = CommandResult.fromJson({
          'commandId': c1,
          'status': 'deferred_v9',
        });
        expect(r.status, CommandStatus.retry);
        expect(r.rawStatus, 'deferred_v9');
        expect(r.statusRecognized, isFalse);
        final known = CommandResult.fromJson({
          'commandId': c1,
          'status': 'retry',
        });
        expect(known.rawStatus, 'retry');
        expect(known.statusRecognized, isTrue);
        final missing = CommandResult.fromJson({'commandId': c1});
        expect(missing.rawStatus, isNull);
        expect(missing.statusRecognized, isFalse);
      },
    );

    test('the SYNC_PROTOCOL.md response example parses', () {
      final doc = docJsonMap('SYNC_PROTOCOL.md', 'Response (HTTP 200):');
      final out = CommandBatchResult.fromJson(doc);
      expect(out.seq, 1234);
      expect(out.results.single.status, CommandStatus.applied);
      expect(out.results.single.replayed, isTrue);
      expect(out.results.single.data, isEmpty);
    });

    test('results must answer the batch one-for-one, in order', () async {
      final short = syncWith(
        (r) async => ok({'results': <Object>[], 'seq': 1}),
      );
      await expectLater(short.postCommands([cmd(c1)]), throwsFormatException);
      final swapped = syncWith(
        (r) async => ok({
          'results': [
            {'commandId': c2, 'status': 'applied'},
            {'commandId': c1, 'status': 'applied'},
          ],
          'seq': 1,
        }),
      );
      await expectLater(
        swapped.postCommands([cmd(c1), cmd(c2)]),
        throwsFormatException,
      );
    });

    test(
      'result ids are compared lowercase (the server lowercases them)',
      () async {
        final api = syncWith(
          (r) async => ok({
            'results': [
              {'commandId': c1, 'status': 'applied'},
            ],
            'seq': 1,
          }),
        );
        final out = await api.postCommands([cmd(c1.toUpperCase())]);
        expect(out.results.single.status, CommandStatus.applied);
      },
    );

    test(
      'transport errors surface as ApiException with their status',
      () async {
        final api = syncWith((r) async => err(413, 'payload_too_large'));
        await expectLater(
          api.postCommands([cmd(c1)]),
          throwsA(isA<ApiException>().having((e) => e.status, 'status', 413)),
        );
      },
    );
  });

  group('Change feed', () {
    test('changes(after: 7) hits /sync/changes?after=7&limit=500', () async {
      late Uri url;
      final api = syncWith((r) async {
        url = r.url;
        return ok({
          'changes': <Object>[],
          'next': 7,
          'hasMore': false,
          'permsKey': 'k',
        });
      });
      await api.changes(after: 7);
      expect(url.path, '/api/sync/changes');
      expect(url.query, 'after=7&limit=500');
      await api.changes(after: 0, limit: 1000);
      expect(url.query, 'after=0&limit=1000');
    });

    test('after and limit are range-checked before sending', () {
      final api = syncWith((r) async => fail('must not send'));
      expect(() => api.changes(after: -1), throwsArgumentError);
      expect(() => api.changes(after: 0, limit: 0), throwsArgumentError);
      expect(() => api.changes(after: 0, limit: 1001), throwsArgumentError);
    });

    test(
      'the SYNC_PROTOCOL.md page example parses (upsert and delete)',
      () async {
        final doc = docJsonMap(
          'SYNC_PROTOCOL.md',
          '`GET /sync/changes?after=<seq>&limit=<n>`',
        );
        final api = syncWith((r) async => ok(doc));
        final page = await api.changes(after: 16);
        expect(page.next, 18);
        expect(page.hasMore, isFalse);
        expect(page.permsKey, 'a1b2c3d4e5f60718');
        final [up, del] = page.changes;
        expect(up.seq, 17);
        expect(up.entity, 'students');
        expect(up.op, ChangeOp.upsert);
        expect(up.data, isEmpty);
        expect(del.entity, 'attendance');
        expect(del.op, ChangeOp.delete);
        expect(del.data, isNull);
      },
    );

    test(
      'an unknown op or entity still parses (an unknown op holds the cursor and asks for an update; an unknown entity is skipped)',
      () {
        final c = Change.fromJson({
          'seq': 5,
          'entity': 'robots',
          'id': 'x',
          'op': 'merge',
          'data': null,
        });
        expect(c.op, ChangeOp.unknown);
        expect(c.entity, 'robots');
        expect(decodeFeedRow('robots', const {}), isNull);
      },
    );

    test('409 cursor_ahead throws CursorAheadException', () async {
      final api = syncWith(
        (r) async => http.Response(
          jsonEncode({
            'error': {'code': 'cursor_ahead'},
          }),
          409,
        ),
      );
      await expectLater(
        api.changes(after: 99),
        throwsA(
          isA<CursorAheadException>()
              .having((e) => e.after, 'after', 99)
              .having((e) => e.status, 'status', 409),
        ),
      );
    });

    test('another 409 is a plain ApiException', () async {
      final api = syncWith((r) async => err(409, 'conflict'));
      await expectLater(
        api.changes(after: 1),
        throwsA(
          isA<ApiException>().having(
            (e) => e is CursorAheadException,
            'cursor_ahead',
            isFalse,
          ),
        ),
      );
    });
  });
}
