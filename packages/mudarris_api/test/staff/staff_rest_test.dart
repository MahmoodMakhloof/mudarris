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
  body == null ? '' : jsonEncode(body),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

/// One recorded request plus a queued answer.
class Recorder {
  Recorder(this.answer);
  http.Response Function(http.Request) answer;
  final requests = <http.Request>[];
  http.Request get last => requests.last;
  Object? get lastBody =>
      last.bodyBytes.isEmpty ? null : jsonDecode(utf8.decode(last.bodyBytes));
  String get lastPath => last.url.path.replaceFirst('/api', '');

  ApiClient client() => ApiClient(
    baseUrl: base,
    http: MockClient((r) async {
      requests.add(r);
      return answer(r);
    }),
    tokens: StaticTokens(),
  );
}

const exam = '0193a1b2-0000-7000-8000-000000000501';
const student = '0193a1b2-0000-7000-8000-000000000101';
const photo = '0193a1b2-0000-7000-8000-00000000f001';
const image = '0193a1b2-0000-7000-8000-00000000a001';

void main() {
  group('StaffApi', () {
    final member = {
      'id': '0193a1b2-0000-7000-8000-000000000801',
      'email': 'cashier@example.com',
      'displayName': 'منى',
      'role': 'cashier',
      'permissions': ['view_students', 'view_payments'],
      'status': 'active',
    };

    test('list / create / update', () async {
      final rec = Recorder((r) => ok([member]));
      final api = StaffApi(rec.client());
      final list = await api.list();
      expect(rec.last.method, 'GET');
      expect(rec.lastPath, '/staff');
      expect(list.single.displayName, 'منى');
      expect(list.single.permissions, ['view_students', 'view_payments']);
      expect(list.single.status, 'active');

      rec.answer = (r) => ok({
        'id': member['id'],
        'email': 'cashier@example.com',
        'initialPassword': 'Xy7-pass-123',
      }, 201);
      final created = await api.create(
        email: 'cashier@example.com',
        displayName: 'منى',
        role: 'cashier',
      );
      expect(rec.last.method, 'POST');
      expect(rec.lastPath, '/staff');
      expect(rec.lastBody, {
        'email': 'cashier@example.com',
        'displayName': 'منى',
        'role': 'cashier',
      });
      expect(created.id, member['id']);
      expect(created.initialPassword, 'Xy7-pass-123');
      expect(created.toString(), isNot(contains('Xy7-pass-123')));

      await api.create(
        email: 'a@b.co',
        displayName: 'x',
        role: 'custom',
        permissions: ['view_students'],
      );
      expect((rec.lastBody as Map)['permissions'], ['view_students']);

      rec.answer = (r) => ok({
        'id': member['id'],
        'email': 'cashier@example.com',
        'initialPassword': 'Again-456',
      });
      final again = await api.newPassword(member['id'] as String);
      expect(rec.last.method, 'POST');
      expect(rec.lastPath, '/staff/${member['id']}/password');
      expect(again.initialPassword, 'Again-456');

      rec.answer = (r) => ok({...member, 'status': 'disabled'});
      final updated = await api.update(
        member['id'] as String,
        status: 'disabled',
      );
      expect(rec.last.method, 'PATCH');
      expect(rec.lastPath, '/staff/${member['id']}');
      expect(rec.lastBody, {'status': 'disabled'});
      expect(updated.status, 'disabled');
      expect(() => api.update('x'), throwsArgumentError);
    });
  });

  group('AccessCodesApi', () {
    test('show / rotate / revokeDevice', () async {
      final rec = Recorder(
        (r) => ok({'parent': 'ABCD-EFGH-JKMN', 'student': 'PQRS-TVWX-YZ01'}),
      );
      final api = AccessCodesApi(rec.client());
      final codes = await api.show(student);
      expect(rec.lastPath, '/students/$student/access-codes');
      expect(codes.parent, 'ABCD-EFGH-JKMN');
      expect(codes.student, 'PQRS-TVWX-YZ01');
      expect(codes.toString(), isNot(contains('ABCD')));

      rec.answer = (r) => ok({'code': 'NEW0-CODE-1234'});
      expect(await api.rotate(student, AccessScope.student), 'NEW0-CODE-1234');
      expect(rec.last.method, 'POST');
      expect(rec.lastPath, '/students/$student/access-codes/student/rotate');

      rec.answer = (r) => ok(null, 204);
      await api.revokeDevice(student, '0193a1b2-0000-7000-8000-000000000f01');
      expect(rec.last.method, 'DELETE');
      expect(
        rec.lastPath,
        '/students/$student/devices/0193a1b2-0000-7000-8000-000000000f01',
      );
    });

    test(
      'the consent: where he stands, a signed paper, who is missing',
      () async {
        final rec = Recorder(
          (r) => ok({
            'asked': true,
            'status': 'given',
            'at': '2026-12-24T05:00:00.000Z',
            'source': 'a_newer_way',
            'guardianName': null,
          }),
        );
        final api = ConsentApi(rec.client());
        final c = await api.show(student);
        expect(rec.lastPath, '/students/$student/consent');
        expect(c.asked, isTrue);
        expect(c.state.status, ConsentStatus.given);
        expect(c.state.source, ConsentSource.unknown);

        await api.record(student, given: true, guardianName: 'طارق حسن');
        expect(rec.last.method, 'POST');
        expect(rec.lastBody, {'decision': 'given', 'guardianName': 'طارق حسن'});
        await api.record(student, given: false);
        expect(rec.lastBody, {'decision': 'withdrawn'});

        rec.answer = (r) => ok({
          'asked': true,
          'total': 12,
          'missing': [student],
        });
        final m = await api.missing();
        expect(rec.lastPath, '/consents/missing');
        expect(m.total, 12);
        expect(m.studentIds, {student});
      },
    );

    test('AccountApi: the copy, and asking to be erased', () async {
      final rec = Recorder((r) => http.Response.bytes([80, 75, 3, 4], 200));
      final api = AccountApi(rec.client());
      expect(await api.export(), [80, 75, 3, 4]);
      expect(rec.lastPath, '/account/export');

      rec.answer = (r) => ok({'requestedAt': null});
      expect(await api.erasureRequestedAt(), isNull);
      rec.answer = (r) => ok({'requestedAt': '2026-12-24T10:00:00.000Z'});
      expect(
        await api.requestErasure('secret123'),
        DateTime.utc(2026, 12, 24, 10),
      );
      expect(rec.last.method, 'POST');
      expect(rec.lastPath, '/account/erasure');
      expect(rec.lastBody, {'password': 'secret123'});
      rec.answer = (r) => ok(null, 204);
      await api.withdrawErasure();
      expect(rec.last.method, 'DELETE');
    });

    test('devices decodes the snake_case rows exactly', () async {
      final rows = fixture('devices.json')! as List;
      expect((rows.first as Map).keys.toList()..sort(), [
        'device_name',
        'id',
        'last_seen_at',
        'revoked_at',
        'scope',
      ]);
      final rec = Recorder((r) => ok(rows));
      final devices = await AccessCodesApi(rec.client()).devices(student);
      expect(rec.lastPath, '/students/$student/devices');
      final [a, b] = devices;
      expect(a.scope, AccessScope.parent);
      expect(a.deviceName, 'Pixel 7');
      expect(a.lastSeenAt, '2026-11-30T20:00:00.000Z');
      expect(a.isRevoked, isFalse);
      expect(b.scope, AccessScope.student);
      expect(b.deviceName, isNull);
      expect(b.revokedAt, '2026-11-02T08:00:00.000Z');
      expect(b.isRevoked, isTrue);
    });
  });

  group('AlertsApi', () {
    test(
      'list parses the NOTIFICATIONS.md example and sends before/limit',
      () async {
        final doc = docJsonMap('NOTIFICATIONS.md', '### `GET /alerts`');
        final rec = Recorder((r) => ok({...doc, 'next': null}));
        final api = AlertsApi(rec.client());
        final page = await api.list();
        expect(rec.last.method, 'GET');
        expect(rec.lastPath, '/alerts');
        expect(rec.last.url.query, '');
        expect(page.items.single.kind, 'pending_registration');
        expect(page.items.single.seen, isFalse);
        expect(page.items.single.data, isEmpty);
        expect(page.unseen, 0);
        expect(page.next, isNull);

        await api.list(before: 'abc', limit: 50);
        expect(rec.last.url.queryParameters, {'before': 'abc', 'limit': '50'});
        expect(() => api.list(limit: 51), throwsArgumentError);
        expect(() => api.list(limit: 0), throwsArgumentError);
      },
    );

    test('seen posts upTo', () async {
      final rec = Recorder((r) => ok(null, 204));
      await AlertsApi(
        rec.client(),
      ).seen('0193a1b2-0000-7000-8000-000000000aa1');
      expect(rec.last.method, 'POST');
      expect(rec.lastPath, '/alerts/seen');
      expect(rec.lastBody, {'upTo': '0193a1b2-0000-7000-8000-000000000aa1'});
    });
  });

  group('ActivityApi', () {
    test('list parses the SYNC_PROTOCOL.md example and pages', () async {
      final doc = docJsonMap('SYNC_PROTOCOL.md', '## Who did what');
      final rec = Recorder((r) => ok(doc));
      final api = ActivityApi(rec.client());
      final page = await api.list();
      expect(rec.last.method, 'GET');
      expect(rec.lastPath, '/activity');
      expect(rec.last.url.query, '');
      final e = page.items.single;
      expect(e.action, 'payment.reopened');
      expect(
        (e.actorName, e.about?.kind, e.about?.name),
        ('منى', 'student', 'أحمد سمير'),
      );
      expect((e.month, e.amount, e.note), ('2026-12', '200.00', 'المبلغ غلط'));
      expect(e.termsAfter, isNull);
      expect(page.next, isNull);

      await api.list(before: 'x', limit: 5, actor: 'a', topic: 'money');
      expect(rec.last.url.queryParameters, {
        'before': 'x',
        'limit': '5',
        'actor': 'a',
        'topic': 'money',
      });
    });

    test('what a student pays, before and after; a new one has no before', () {
      Map<String, Object?> entry(Object? before) => {
        'id': 'e',
        'at': '2026-12-20T17:30:00.000Z',
        'action': 'student.terms_changed',
        'topic': 'money',
        'actor': null,
        'about': {'kind': 'student', 'id': null, 'name': 'هنا'},
        'terms': {
          'before': before,
          'after': {'discountType': 'free'},
        },
      };
      final changed = ActivityEntry.fromJson(entry({'discountType': 'none'}));
      expect(changed.termsBefore, {'discountType': 'none'});
      expect(changed.termsAfter, {'discountType': 'free'});
      expect(changed.about?.id, isNull);
      expect(ActivityEntry.fromJson(entry(null)).termsBefore, isNull);
    });
  });

  group('ReportsApi', () {
    test('money(month) parses the SYNC_PROTOCOL.md example as Money', () async {
      final doc = docJsonMap(
        'SYNC_PROTOCOL.md',
        '### Month report: GET /reports/money',
      );
      final rec = Recorder((r) => ok(doc));
      final api = ReportsApi(rec.client());
      final report = await api.money('2026-11');
      expect(rec.lastPath, '/reports/money');
      expect(rec.last.url.queryParameters, {'month': '2026-11'});
      expect(report.month, '2026-11');
      expect(report.expected, const Money(60000));
      expect(report.collected + report.outstanding, report.expected);
      expect(report.overdueOutstanding, const Money(10000));
      expect(report.creditTotal, const Money(5000));
      expect(report.counts.overdue, 1);
      expect(report.counts.cancelled, 1);
      expect(() => api.money('2026-1'), throwsArgumentError);
    });
  });

  group('ExamFilesApi', () {
    test('questionsUrl / essaysUrl', () async {
      final rec = Recorder(
        (r) => ok({
          'url': 'https://r2.example/q.json?sig=1',
          'expiresAt': '2026-12-02T10:05:00.000Z',
          'hash': 'ab' * 32,
          'bytes': 2048,
        }),
      );
      final api = ExamFilesApi(rec.client());
      final q = await api.questionsUrl(exam);
      expect(rec.lastPath, '/exams/$exam/questions-url');
      expect(q.hash, 'ab' * 32);
      expect(q.bytes, 2048);
      await api.essaysUrl(exam);
      expect(rec.lastPath, '/exams/$exam/essays-url');
    });

    test('imageUrls', () async {
      final rec = Recorder(
        (r) => ok({
          'items': [
            {
              'imageId': image,
              'url': 'https://r2.example/i',
              'expiresAt': '2026-12-02T10:05:00.000Z',
            },
          ],
          'unknown': ['0193a1b2-0000-7000-8000-00000000a009'],
        }),
      );
      final api = ExamFilesApi(rec.client());
      final out = await api.imageUrls(exam, ExamFileSet.essays, [
        image,
        '0193a1b2-0000-7000-8000-00000000a009',
      ]);
      expect(rec.last.method, 'POST');
      expect(rec.lastPath, '/exams/$exam/image-urls');
      expect(rec.last.url.queryParameters, {'set': 'essays'});
      expect(rec.lastBody, {
        'imageIds': [image, '0193a1b2-0000-7000-8000-00000000a009'],
      });
      expect(out.items.single.imageId, image);
      expect(out.unknown, ['0193a1b2-0000-7000-8000-00000000a009']);
      expect(
        () => api.imageUrls(exam, ExamFileSet.questions, const []),
        throwsArgumentError,
      );
      expect(
        () =>
            api.imageUrls(exam, ExamFileSet.questions, List.filled(301, image)),
        throwsArgumentError,
      );
    });

    test('answerPhotoUploadUrls / answerPhotoReadUrls', () async {
      final rec = Recorder(
        (r) => ok({
          'items': [
            {
              'studentId': student,
              'photoId': photo,
              'url': 'https://r2.example/put',
              'expiresAt': '2026-12-02T10:10:00.000Z',
              'headers': {
                'Content-Type': 'image/jpeg',
                'Content-Length': '1234',
              },
            },
          ],
        }),
      );
      final api = ExamFilesApi(rec.client());
      final up = await api.answerPhotoUploadUrls(exam, [
        const AnswerPhotoUpload(
          studentId: student,
          photoId: photo,
          contentType: 'image/jpeg',
          bytes: 1234,
        ),
      ]);
      expect(rec.lastPath, '/exams/$exam/answer-photos/upload-urls');
      expect(rec.lastBody, {
        'photos': [
          {
            'studentId': student,
            'photoId': photo,
            'contentType': 'image/jpeg',
            'bytes': 1234,
          },
        ],
      });
      expect(up.single.headers, {
        'Content-Type': 'image/jpeg',
        'Content-Length': '1234',
      });
      expect(up.single.photoId, photo);

      rec.answer = (r) => ok({
        'items': [
          {
            'studentId': student,
            'photoId': photo,
            'url': 'https://r2.example/get',
            'expiresAt': '2026-12-02T10:05:00.000Z',
          },
        ],
        'unknown': [
          {
            'studentId': student,
            'photoId': '0193a1b2-0000-7000-8000-00000000f009',
          },
        ],
      });
      final read = await api.answerPhotoReadUrls(exam, const [
        AnswerPhotoRef(studentId: student, photoId: photo),
        AnswerPhotoRef(
          studentId: student,
          photoId: '0193a1b2-0000-7000-8000-00000000f009',
        ),
      ]);
      expect(rec.lastPath, '/exams/$exam/answer-photos/read-urls');
      expect((rec.lastBody as Map)['items'], hasLength(2));
      expect(read.items.single.url, 'https://r2.example/get');
      expect(
        read.unknown.single.photoId,
        '0193a1b2-0000-7000-8000-00000000f009',
      );
    });

    test('bank image upload and read URLs', () async {
      final rec = Recorder(
        (r) => ok({
          'items': [
            {
              'imageId': image,
              'url': 'https://r2.example/put',
              'expiresAt': '2026-12-02T10:10:00.000Z',
              'headers': {'Content-Type': 'image/png', 'Content-Length': '99'},
            },
          ],
        }),
      );
      final api = ExamFilesApi(rec.client());
      final up = await api.bankImageUploadUrls(const [
        BankImageUpload(imageId: image, contentType: 'image/png', bytes: 99),
      ]);
      expect(rec.lastPath, '/question-bank/image-upload-urls');
      expect(rec.lastBody, {
        'items': [
          {'imageId': image, 'contentType': 'image/png', 'bytes': 99},
        ],
      });
      expect(up.single.headers['Content-Length'], '99');

      rec.answer = (r) => ok({
        'items': [
          {
            'imageId': image,
            'url': 'https://r2.example/get',
            'expiresAt': '2026-12-02T10:05:00.000Z',
          },
        ],
      });
      final read = await api.bankImageReadUrls([image]);
      expect(rec.lastPath, '/question-bank/image-read-urls');
      expect(rec.lastBody, {
        'imageIds': [image],
      });
      expect(read.single.url, 'https://r2.example/get');
    });

    test(
      'lanSecret / rotateLanSecret (with and without secret keys)',
      () async {
        const secret = 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8';
        final rec = Recorder(
          (r) => ok({
            'current': {'version': 2, 'secret': secret},
            'previous': {
              'version': 1,
              'secret': secret,
              'validUntil': '2026-12-03T10:00:00.000Z',
            },
          }),
        );
        final api = ExamFilesApi(rec.client());
        final s = await api.lanSecret();
        expect(rec.last.method, 'GET');
        expect(rec.lastPath, '/exams/lan-secret');
        expect(s.current.version, 2);
        expect(s.current.secret, secret);
        expect(s.previous!.validUntil, '2026-12-03T10:00:00.000Z');
        expect(s.toString(), isNot(contains(secret)));

        rec.answer = (r) => ok({
          'current': {'version': 3},
          'previous': {'version': 2, 'validUntil': '2026-12-03T11:00:00.000Z'},
        });
        final blind = await api.rotateLanSecret();
        expect(rec.last.method, 'POST');
        expect(rec.lastPath, '/exams/lan-secret/rotate');
        expect(blind.current.version, 3);
        expect(blind.current.secret, isNull);
        expect(blind.previous!.secret, isNull);
        expect(blind.hasSecrets, isFalse);

        rec.answer = (r) => ok({
          'current': {'version': 1},
          'previous': null,
        });
        expect((await api.rotateLanSecret()).previous, isNull);
      },
    );

    test('resultsSummary parses the SYNC_PROTOCOL.md example', () async {
      final doc = docJsonMap('SYNC_PROTOCOL.md', '### Results summary');
      final rec = Recorder((r) => ok(doc));
      final s = await ExamFilesApi(rec.client()).resultsSummary(exam);
      expect(rec.lastPath, '/exams/$exam/results/summary');
      expect(s.participants, 4);
      expect(s.blocked, 1);
      expect(s.average, const Marks(8000));
      expect(s.ranking.single.rank, 1);
      expect(s.ranking.single.effectiveScore, const Marks(900));
      expect(s.ranking.single.status, ResultStatus.submitted);
      expect(s.ranking.single.essayState, EssayState.none);

      rec.answer = (r) => ok({
        ...doc,
        'average': null,
        'highest': null,
        'lowest': null,
        'ranking': <Object>[],
      });
      final empty = await ExamFilesApi(rec.client()).resultsSummary(exam);
      expect(empty.average, isNull);
      expect(empty.ranking, isEmpty);
    });
  });

  group('DevicesApi', () {
    test("putPushToken always sends platform 'android'", () async {
      final rec = Recorder((r) => ok(null, 204));
      final api = DevicesApi(rec.client());
      await api.putPushToken('fcm-token-1');
      expect(rec.last.method, 'PUT');
      expect(rec.lastPath, '/devices/push-token');
      expect(rec.lastBody, {'token': 'fcm-token-1', 'platform': 'android'});
      await api.putPushToken('fcm-token-1', deviceName: 'Galaxy A54');
      expect(rec.lastBody, {
        'token': 'fcm-token-1',
        'platform': 'android',
        'deviceName': 'Galaxy A54',
      });
    });

    test('deletePushToken sends the token in a DELETE body', () async {
      final rec = Recorder((r) => ok(null, 204));
      await DevicesApi(rec.client()).deletePushToken('fcm-token-1');
      expect(rec.last.method, 'DELETE');
      expect(rec.lastPath, '/devices/push-token');
      expect(rec.lastBody, {'token': 'fcm-token-1'});
    });
  });

  group('ProfileApi', () {
    test('get returns the profile (no id), slug and links; setSlug', () async {
      final profile =
          (fixture('feed/teacher_profiles.json')! as Map)
              .cast<String, dynamic>()
            ..remove('id');
      final rec = Recorder(
        (r) => ok({
          ...profile,
          'slug': 'ahmed-sami',
          'links': [fixture('feed/teacher_links.json')],
        }),
      );
      final api = ProfileApi(rec.client());
      final p = await api.get();
      expect(rec.lastPath, '/profile');
      expect(p.slug, 'ahmed-sami');
      expect(p.profile.idOrNull, isNull);
      expect(() => p.profile.id, throwsStateError);
      expect(p.profile.billing.siblingDiscountPercent, '12.50');
      expect(p.links.single.platform, LinkPlatform.youtube);

      rec.answer = (r) => ok({'slug': 'new-slug'});
      expect(await api.setSlug('new-slug'), 'new-slug');
      expect(rec.last.method, 'PUT');
      expect(rec.lastPath, '/profile/slug');
      expect(rec.lastBody, {'slug': 'new-slug'});
    });

    test(
      'a picture goes out as it is, and one that is not there is gone',
      () async {
        final rec = Recorder(
          (r) => ok({'kind': 'logo', 'version': '00112233445566aa'}),
        );
        final api = ProfileApi(rec.client());
        expect(
          await api.uploadMedia(PageMedia.logo, [1, 2, 3], 'image/png'),
          '00112233445566aa',
        );
        expect(rec.last.method, 'POST');
        expect(rec.lastPath, '/profile/media/logo');
        expect(rec.last.headers['content-type'], 'image/png');
        expect(rec.last.headers['authorization'], 'Bearer acc-1');
        expect(rec.last.bodyBytes, [1, 2, 3]);

        rec.answer = (r) => http.Response.bytes([1, 2, 3], 200);
        expect(await api.publicMedia('ahmed', PageMedia.logo, '0011'), [
          1,
          2,
          3,
        ]);
        expect(rec.last.method, 'GET');
        expect(rec.lastPath, '/public/t/ahmed/media/logo');
        expect(rec.last.url.queryParameters, {'v': '0011'});
        expect(rec.last.headers, isNot(contains('authorization')));

        rec.answer = (r) => http.Response('', 204);
        await api.removeMedia(PageMedia.cover);
        expect(rec.last.method, 'DELETE');
        expect(rec.lastPath, '/profile/media/cover');

        http.Response error(int status, String code) => http.Response(
          jsonEncode({
            'error': {'code': code, 'message': code},
          }),
          status,
        );
        rec.answer = (r) => error(404, 'not_found');
        await api.removeMedia(PageMedia.cover);
        expect(await api.publicMedia('ahmed', PageMedia.cover, '0011'), isNull);
        rec.answer = (r) => error(403, 'forbidden');
        await expectLater(
          api.removeMedia(PageMedia.cover),
          throwsA(isA<ApiException>()),
        );
      },
    );

    test('slug_taken surfaces as ApiException', () async {
      final rec = Recorder(
        (r) => http.Response(
          jsonEncode({
            'error': {
              'code': 'slug_taken',
              'message': 'This address is already taken',
            },
          }),
          409,
        ),
      );
      await expectLater(
        ProfileApi(rec.client()).setSlug('taken'),
        throwsA(
          isA<ApiException>().having((e) => e.code, 'code', 'slug_taken'),
        ),
      );
    });
  });
}
