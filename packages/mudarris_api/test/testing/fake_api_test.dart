import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_api/testing.dart';
import 'package:test/test.dart';

const studentA = '0193a1b2-0000-7000-8000-000000000101';
const studentB = '0193a1b2-0000-7000-8000-000000000102';
const groupA = '0193a1b2-0000-7000-8000-000000000201';
const examA = '0193a1b2-0000-7000-8000-000000000501';
const ts = '2026-12-01T09:30:00+02:00';

/// The fake's clock: 2026-12-01 10:00 UTC.
DateTime fixedNow() => DateTime.utc(2026, 12, 1, 10);

Command cmd(String type, Object payload, {String? id, String clientTs = ts}) =>
    Command(
      commandId: id ?? newId(),
      type: type,
      payload: payload,
      clientTs: clientTs,
    );

/// Signs in on [fake] and returns the clients a test needs.
class Harness {
  Harness(this.fake, this.session);

  final FakeApi fake;
  final FakeSession session;

  ApiClient get api => session.api;
  SyncApi get sync => SyncApi(api);
  StaffAuthApi get auth => session.auth;

  static Future<Harness> start({
    String email = FakeApi.ownerEmail,
    String password = FakeApi.ownerPassword,
    FakeApi? fake,
  }) async {
    final f = fake ?? FakeApi(clock: fixedNow);
    final s = await f.signIn(email: email, password: password);
    return Harness(f, s);
  }

  Future<CommandBatchResult> send(List<Command> cmds) =>
      sync.postCommands(cmds);

  Future<CommandResult> one(Command c) async =>
      (await send([c])).results.single;

  /// Every change from 0, all pages.
  Future<List<Change>> pullAll({int after = 0}) async {
    final out = <Change>[];
    var cursor = after;
    while (true) {
      final p = await sync.changes(after: cursor, limit: 1000);
      out.addAll(p.changes);
      cursor = p.next;
      if (!p.hasMore) return out;
    }
  }
}

Map<String, Object?> studentCreate(
  String id, {
  String? cardCode,
  String name = 'يوسف',
}) => {'id': id, 'cardCode': cardCode ?? '7KQ2M9XA', 'name': name};

void main() {
  group('auth', () {
    test('login: wrong password is 401 invalid_credentials', () async {
      final fake = FakeApi(clock: fixedNow);
      final auth = StaffAuthApi(
        ApiClient(baseUrl: fake.baseUrl, http: fake.client),
      );
      await expectLater(
        auth.login(FakeApi.ownerEmail, 'nope-nope'),
        throwsA(
          isA<ApiException>()
              .having((e) => e.status, 'status', 401)
              .having((e) => e.code, 'code', 'invalid_credentials'),
        ),
      );
      final s = await auth.login(FakeApi.ownerEmail, FakeApi.ownerPassword);
      expect(s.user.email, FakeApi.ownerEmail);
      expect(s.tenant.id, FakeApi.tenantId);
      expect(s.mustChangePassword, isFalse);
    });

    test(
      'refresh rotates; a reused token is 401 token_reused and kills the family',
      () async {
        final h = await Harness.start();
        final first = (await h.session.tokens.refreshToken())!;
        final pair = await h.auth.refresh(first);
        expect(pair.refreshToken, isNot(first));
        await expectLater(
          h.auth.refresh(first),
          throwsA(
            isA<ApiException>()
                .having((e) => e.status, 'status', 401)
                .having((e) => e.code, 'code', 'token_reused'),
          ),
        );
        // auth.service.ts revokeFamily: the successor dies with the reused token.
        await expectLater(
          h.auth.refresh(pair.refreshToken),
          throwsA(
            isA<ApiException>().having((e) => e.code, 'code', 'token_reused'),
          ),
        );
        await expectLater(
          h.auth.refresh('never-issued'),
          throwsA(
            isA<ApiException>().having((e) => e.code, 'code', 'invalid_token'),
          ),
        );
      },
    );

    test(
      'every route needs the current Bearer; expireAccess() forces one refresh',
      () async {
        final h = await Harness.start();
        final raw = await h.fake.client.get(
          h.fake.baseUrl.replace(path: '/api/auth/me'),
        );
        expect(raw.statusCode, 401);
        expect(jsonDecode(raw.body)['error']['code'], 'unauthorized');

        final before = await h.session.tokens.accessToken();
        h.fake.expireAccess();
        final claims = await h.auth.me(); // 401 -> refresh -> retry
        expect(claims.userId, FakeApi.ownerId);
        expect(claims.tenantId, FakeApi.tenantId);
        expect(claims.role, 'owner');
        expect(await h.session.tokens.accessToken(), isNot(before));
        expect(h.fake.refreshCount, 1);
      },
    );

    test(
      'change-password: wrong_password, then revokes other sessions and push tokens',
      () async {
        final h = await Harness.start();
        final other = await h.fake.signIn(); // a second device of the same user
        await DevicesApi(h.api).putPushToken('fcm-1');
        await expectLater(
          h.auth.changePassword(
            current: 'wrong-pass',
            next: 'new-password-1',
            refreshToken: (await h.session.tokens.refreshToken())!,
          ),
          throwsA(
            isA<ApiException>()
                .having((e) => e.status, 'status', 400)
                .having((e) => e.code, 'code', 'wrong_password'),
          ),
        );
        await h.auth.changePassword(
          current: FakeApi.ownerPassword,
          next: 'new-password-1',
          refreshToken: (await h.session.tokens.refreshToken())!,
        );
        expect(h.fake.pushTokensOf(FakeApi.ownerId), isEmpty);
        await expectLater(
          other.auth.refresh((await other.tokens.refreshToken())!),
          throwsA(
            isA<ApiException>().having((e) => e.code, 'code', 'token_reused'),
          ),
        );
        // This device keeps its family.
        await h.auth.refresh((await h.session.tokens.refreshToken())!);
        final again = await h.fake.signIn(password: 'new-password-1');
        expect(again.session.user.id, FakeApi.ownerId);
      },
    );

    test(
      'mustChangePassword: 403 must_change_password except change-password',
      () async {
        final fake = FakeApi(clock: fixedNow);
        fake.addStaff(
          email: 'new@mudarris.test',
          password: 'initial-pass',
          role: 'assistant',
          perms: const ['view_students'],
          mustChangePassword: true,
        );
        final s = await fake.signIn(
          email: 'new@mudarris.test',
          password: 'initial-pass',
        );
        expect(s.session.mustChangePassword, isTrue);
        await expectLater(
          s.auth.me(),
          throwsA(
            isA<ApiException>()
                .having((e) => e.status, 'status', 403)
                .having((e) => e.code, 'code', 'must_change_password'),
          ),
        );
        await s.auth.changePassword(
          current: 'initial-pass',
          next: 'changed-pass-1',
          refreshToken: (await s.tokens.refreshToken())!,
        );
        expect((await s.auth.me()).role, 'assistant');
      },
    );

    test(
      'logout revokes the family and drops the push token; reset request is 202',
      () async {
        final h = await Harness.start();
        await DevicesApi(h.api).putPushToken('fcm-9');
        final rt = (await h.session.tokens.refreshToken())!;
        await h.auth.logout(rt, pushToken: 'fcm-9');
        expect(h.fake.pushTokensOf(FakeApi.ownerId), isEmpty);
        await expectLater(
          h.auth.refresh(rt),
          throwsA(
            isA<ApiException>().having((e) => e.code, 'code', 'token_reused'),
          ),
        );
        await h.auth.requestPasswordReset('anyone@example.com');
        expect(h.fake.passwordResetRequests, ['anyone@example.com']);
      },
    );
  });

  group('commands', () {
    test(
      'same commandId + same payload is replayed: true and writes nothing',
      () async {
        final h = await Harness.start();
        final c = cmd('student.create', studentCreate(studentA));
        final first = await h.send([c]);
        expect(first.results.single.status, CommandStatus.applied);
        expect(first.results.single.entityId, studentA);
        expect(first.results.single.replayed, isFalse);

        // Key order does not matter (payload equality ignores key order).
        final reordered = Command(
          commandId: c.commandId.toUpperCase(),
          type: c.type,
          payload: {'name': 'يوسف', 'cardCode': '7KQ2M9XA', 'id': studentA},
          clientTs: c.clientTs,
        );
        final again = await h.send([reordered]);
        expect(again.results.single.status, CommandStatus.applied);
        expect(again.results.single.replayed, isTrue);
        expect(again.results.single.entityId, studentA);
        expect(again.seq, first.seq, reason: 'a replay bumps no seq');
      },
    );

    test(
      'same commandId with a different payload is rejected command_id_reused',
      () async {
        final h = await Harness.start();
        final id = newId();
        await h.one(cmd('student.create', studentCreate(studentA), id: id));
        final r = await h.one(
          cmd('student.create', studentCreate(studentA, name: 'آخر'), id: id),
        );
        expect(r.status, CommandStatus.rejected);
        expect(r.code, 'command_id_reused');
        expect(h.fake.sync.row('students', studentA)!['name'], 'يوسف');
      },
    );

    test(
      'retryFromIndex(1) gives [applied, retry, retry]; retries are not stored',
      () async {
        final h = await Harness.start();
        final cs = [
          cmd('student.create', studentCreate(studentA)),
          cmd('student.create', studentCreate(studentB, cardCode: 'AB12CD34')),
          cmd('student.patch', {
            'id': studentA,
            'fields': {'name': 'جديد'},
          }),
        ];
        h.fake.retryFromIndex(1);
        final r = await h.send(cs);
        expect(r.results.map((x) => x.status), [
          CommandStatus.applied,
          CommandStatus.retry,
          CommandStatus.retry,
        ]);
        expect(h.fake.sync.row('students', studentB), isNull);

        final again = await h.send(cs); // switch is one-shot
        expect(again.results.map((x) => x.replayed), [true, false, false]);
        expect(
          again.results.map((x) => x.status),
          everyElement(CommandStatus.applied),
        );
      },
    );

    test(
      'unknown type is rejected unknown_command; other contract types apply',
      () async {
        final h = await Harness.start();
        final r = await h.send([
          cmd('student.teleport', {'id': studentA}),
          cmd('essay.grade', {
            'examId': examA,
            'studentId': studentA,
            'questionId': groupA,
            'marks': '2.00',
          }),
        ]);
        expect(r.results[0].status, CommandStatus.rejected);
        expect(r.results[0].code, 'unknown_command');
        expect(r.results[1].status, CommandStatus.applied);
        expect(
          h.fake.sync.recorded.map((c) => c.type),
          contains('essay.grade'),
        );
        // Stored: a resend replays the rejection.
        final again = await h.one(
          cmd('student.teleport', {'id': studentA}, id: r.results[0].commandId),
        );
        expect(again.code, 'unknown_command');
        expect(again.replayed, isTrue);
      },
    );

    test(
      'malformed command alone is validation_failed; bad envelope is 400; >512 KB is 413',
      () async {
        final h = await Harness.start();
        final r = await h.send([
          cmd('student.create', studentCreate(studentA), clientTs: 'yesterday'),
          cmd('student.create', {
            ...studentCreate(studentB, cardCode: 'AB12CD34'),
            'extra': 1,
          }),
          cmd('student.create', studentCreate(studentB, cardCode: 'AB12CD34')),
        ]);
        expect(r.results.map((x) => x.code), [
          'validation_failed',
          'validation_failed',
          null,
        ]);

        await expectLater(
          h.api.send('POST', '/sync/commands', json: {'commands': []}),
          throwsA(
            isA<ApiException>()
                .having((e) => e.status, 'status', 400)
                .having((e) => e.code, 'code', 'validation_failed'),
          ),
        );
        await expectLater(
          h.api.send(
            'POST',
            '/sync/commands',
            json: {
              'commands': [
                {
                  'commandId': 'x' * 600000,
                  'type': 't',
                  'payload': {},
                  'clientTs': ts,
                },
              ],
            },
          ),
          throwsA(isA<ApiException>().having((e) => e.status, 'status', 413)),
        );
      },
    );

    test('a role without the permission is rejected forbidden', () async {
      final fake = FakeApi(clock: fixedNow);
      fake.addStaff(
        email: 'cashier@mudarris.test',
        password: 'cashier-pass',
        role: 'cashier',
        perms: const ['view_students', 'collect_payments'],
      );
      final h = await Harness.start(
        fake: fake,
        email: 'cashier@mudarris.test',
        password: 'cashier-pass',
      );
      final r = await h.one(cmd('student.create', studentCreate(studentA)));
      expect(r.code, 'forbidden');
    });

    test(
      'failNextCommands(503): nothing applied; afterApplying replays on resend',
      () async {
        final h = await Harness.start();
        final c = cmd('student.create', studentCreate(studentA));
        h.fake.failNextCommands(503);
        await expectLater(
          h.send([c]),
          throwsA(isA<ApiException>().having((e) => e.status, 'status', 503)),
        );
        expect(h.fake.sync.row('students', studentA), isNull);

        h.fake.failNextCommands(500, afterApplying: true);
        await expectLater(h.send([c]), throwsA(isA<ApiException>()));
        expect(h.fake.sync.row('students', studentA), isNotNull);
        final again = await h.send([c]);
        expect(again.results.single.replayed, isTrue);
        expect(h.fake.commandBodies, hasLength(3));
        expect(
          h.fake.commandBodies.toSet(),
          hasLength(1),
          reason: 'identical resends',
        );
      },
    );

    test(
      'student.create: card collision gets data.cardCode; patch no-op adds no seq',
      () async {
        final h = await Harness.start();
        await h.one(cmd('student.create', studentCreate(studentA)));
        final r = await h.one(cmd('student.create', studentCreate(studentB)));
        final newCode = r.data!['cardCode'] as String;
        expect(isCardCode(newCode), isTrue);
        expect(newCode, isNot('7KQ2M9XA'));
        expect(h.fake.sync.row('students', studentB)!['cardCode'], newCode);

        final dup = await h.one(cmd('student.create', studentCreate(studentA)));
        expect(dup.code, 'already_exists');

        final p1 = await h.send([
          cmd('student.patch', {
            'id': studentA,
            'fields': {'phone': '+20 10 1234 5678'},
          }),
        ]);
        expect(h.fake.sync.row('students', studentA)!['phone'], '01012345678');
        final p2 = await h.send([
          cmd('student.patch', {
            'id': studentA,
            'fields': {'phone': '01012345678'},
          }),
        ]);
        expect(
          p2.seq,
          p1.seq,
          reason: 'a patch that changes nothing bumps no seq',
        );
        final bad = await h.one(
          cmd('student.patch', {
            'id': studentA,
            'fields': {'phone': ''},
          }),
        );
        expect(bad.code, 'validation_failed');
      },
    );

    test('group.create/patch and entity.delete soft deletes', () async {
      final h = await Harness.start();
      final r = await h.send([
        cmd('group.create', {
          'id': groupA,
          'name': 'تالتة',
          'subject': 'رياضيات',
          'stage': 'preparatory',
          'gradeYear': '3rd_preparatory',
          'pricePerMonth': '250.00',
        }),
        cmd('group.patch', {
          'id': groupA,
          'fields': {'name': 'تالتة ب'},
        }),
        cmd('student.create', {...studentCreate(studentA), 'groupId': groupA}),
        cmd('entity.delete', {'entity': 'student', 'id': studentA}),
        cmd('entity.delete', {'entity': 'group', 'id': groupA}),
        cmd('group.patch', {
          'id': groupA,
          'fields': {'name': 'x'},
        }),
      ]);
      expect(
        r.results.take(5).map((x) => x.status),
        everyElement(CommandStatus.applied),
      );
      expect(r.results[5].code, 'entity_deleted');
      expect(h.fake.sync.row('groups', groupA)!['status'], 'deleted');
      expect(h.fake.sync.row('students', studentA)!['deletedAt'], isNotNull);
    });

    test('student.erase forgets who he was and what he did', () async {
      final h = await Harness.start();
      await h.send([cmd('student.create', studentCreate(studentA))]);
      h.fake.seedEntity('groups', {'id': groupA, 'name': 'ج'});
      final mark = {
        'studentId': studentA,
        'groupId': groupA,
        'date': '2026-12-01',
        'status': 'present',
      };
      await h.send([cmd('attendance.mark', mark)]);
      final r = await h.send([
        cmd('student.erase', {'id': studentA}),
      ]);
      expect(r.results.single.status, CommandStatus.applied);
      final row = h.fake.sync.row('students', studentA)!;
      expect(row['deletedAt'], isNotNull);
      for (final k in ['phone', 'parentName', 'parentPhone', 'notes']) {
        expect(row[k], isNull, reason: k);
      }
      expect(
        h.fake.sync.row(
          'attendance',
          sessionRowId(SessionKind.attendance, studentA, groupA, '2026-12-01'),
        ),
        isNull,
      );
    });

    test(
      'attendance.mark uses the natural-key id; identical re-mark is a no-op; clear deletes',
      () async {
        final h = await Harness.start();
        h.fake.seedEntity('students', {'id': studentA, 'name': 'يوسف'});
        h.fake.seedEntity('groups', {'id': groupA, 'name': 'ج'});
        final mark = {
          'studentId': studentA,
          'groupId': groupA,
          'date': '2026-12-01',
          'status': 'present',
        };
        final rowId = sessionRowId(
          SessionKind.attendance,
          studentA,
          groupA,
          '2026-12-01',
        );
        final a = await h.send([cmd('attendance.mark', mark)]);
        expect(a.results.single.entityId, rowId);
        expect(
          h.fake.sync.row('attendance', rowId)!['markedBy'],
          FakeApi.ownerId,
        );
        final b = await h.send([cmd('attendance.mark', mark)]);
        expect(b.seq, a.seq);
        final tooLate = await h.one(
          cmd('attendance.mark', {...mark, 'date': '2026-12-03'}),
        );
        expect(tooLate.code, 'validation_failed');
        final hw = await h.one(
          cmd('homework.mark', {...mark, 'status': 'done'}),
        );
        expect(
          hw.entityId,
          sessionRowId(SessionKind.homework, studentA, groupA, '2026-12-01'),
        );

        await h.one(
          cmd('attendance.clear', {
            'studentId': studentA,
            'groupId': groupA,
            'date': '2026-12-01',
          }),
        );
        final feed = await h.pullAll();
        final entry = feed.singleWhere((c) => c.entity == 'attendance');
        expect(entry.op, ChangeOp.delete);
        expect(entry.id, rowId);
      },
    );
  });

  group('classes and expenses', () {
    late Harness h;
    const key = {'groupId': groupA, 'date': '2026-12-01'};
    final id = classDayId(groupA, '2026-12-01');

    setUp(() async {
      h = await Harness.start();
      h.fake.seedEntity('groups', {'id': groupA, 'name': 'ج'});
    });

    Map<String, dynamic>? row() => h.fake.sync.row('class_days', id);

    test(
      'class.log and class.plan share one row, gone once it is empty',
      () async {
        final r = await h.one(
          cmd('class.log', {...key, 'topic': ' الجبر ', 'homework': 'ص 40'}),
        );
        expect(r.entityId, id);
        await h.one(
          cmd('class.plan', {
            ...key,
            'plan': 'moved',
            'newDate': '2026-12-02',
            'newTime': '18:00',
          }),
        );
        expect(ClassDayRow.fromJson(row()!).topic, 'الجبر');
        expect(ClassDayRow.fromJson(row()!).change!.heldOn, '2026-12-02');
        // One field alone leaves the other.
        await h.one(cmd('class.log', {...key, 'topic': null}));
        expect(row()!['homework'], 'ص 40');
        await h.one(cmd('class.log', {...key, 'homework': ''}));
        expect(row()!['plan'], 'moved');
        await h.one(cmd('class.plan', {...key, 'plan': null}));
        expect(row(), isNull);
      },
    );

    test('what the server refuses', () async {
      Future<String?> code(String type, Map<String, Object?> p) async =>
          (await h.one(cmd(type, {...key, ...p}))).code;
      expect(await code('class.log', {}), 'validation_failed');
      expect(
        await code('class.log', {'date': '2026-12-03', 'topic': 'س'}),
        'validation_failed',
      );
      expect(
        await code('class.log', {'groupId': examA, 'topic': 'س'}),
        'not_found',
      );
      expect(await code('class.plan', {'plan': 'moved'}), 'validation_failed');
      expect(
        await code('class.plan', {'plan': 'cancelled', 'newTime': '18:00'}),
        'validation_failed',
      );
      expect(
        await code('class.plan', {'plan': 'extra', 'newTime': '6:00'}),
        'validation_failed',
      );
      expect(row(), isNull);
    });

    test('an expense is saved, changed and deleted', () async {
      final e = newId();
      Map<String, Object?> save(String amount) => {
        'id': e,
        'date': '2026-12-01',
        'category': 'rent',
        'amount': amount,
        'note': ' القاعة ',
      };
      await h.one(cmd('expense.save', save('1500')));
      final seen = ExpenseRow.fromJson(h.fake.sync.row('expenses', e)!);
      expect(seen.amount.toWire(), '1500.00');
      expect(seen.note, 'القاعة');
      expect(seen.createdBy, FakeApi.ownerId);
      await h.one(cmd('expense.save', save('900.50')));
      expect(h.fake.sync.row('expenses', e)!['amount'], '900.50');
      await h.one(cmd('expense.delete', {'id': e}));
      expect(h.fake.sync.row('expenses', e), isNull);
    });
  });

  group('money', () {
    late Harness h;
    final inv = invoiceId(studentA, '2026-12');

    setUp(() async {
      h = await Harness.start();
      h.fake.seedEntity('students', {'id': studentA, 'name': 'يوسف'});
      h.fake.seedEntity('invoices', {
        'id': inv,
        'studentId': studentA,
        'month': '2026-12',
        'gross': '150.00',
        'net': '150.00',
      });
    });

    Command pay(String amount, {String? id, String clientTs = ts}) => cmd(
      'payment.record',
      {'studentId': studentA, 'month': '2026-12', 'amount': amount},
      id: id,
      clientTs: clientTs,
    );

    test(
      'two payments of 100.00 against net 150.00: collected 200.00, overpaid 50.00, paid',
      () async {
        final r = await h.send([pay('100.00'), pay('100.00')]);
        final last = r.results.last;
        expect(last.entityId, inv);
        expect(last.data, {
          'status': 'paid',
          'collected': '200.00',
          'remaining': '0.00',
          'overpaid': '50.00',
        });
        final row = InvoiceRow.fromJson(h.fake.sync.row('invoices', inv)!);
        expect(row.collected, Money.parse('200.00'));
        expect(row.overpaid, Money.parse('50.00'));
        expect(row.status, InvoiceStatus.paid);
        expect(
          h.fake.sync.row('student_credits', studentA)!['balance'],
          '50.00',
        );
        final conflict = h.fake.sync.rows('money_conflicts').single;
        expect(conflict['kind'], 'overpayment');
        expect(conflict['amount'], '50.00');
        expect(conflict['status'], 'open');
        // The event id is the commandId.
        expect(
          h.fake.sync.row(
            'payment_events',
            r.results.first.commandId,
          )!['amount'],
          '100.00',
        );
      },
    );

    test(
      'a payment made for an unknown invoice creates it (origin payment)',
      () async {
        final r = await h.one(
          cmd('payment.record', {
            'studentId': studentA,
            'month': '2026-11',
            'amount': '20.00',
          }),
        );
        expect(r.entityId, invoiceId(studentA, '2026-11'));
        expect(h.fake.sync.row('invoices', r.entityId!)!['origin'], 'payment');
      },
    );

    test(
      'payment.reopen voids earlier payments; unseen ones form a voided_payment conflict',
      () async {
        final seen = pay('100.00', clientTs: '2026-12-01T08:00:00+02:00');
        final unseen = pay('30.00', clientTs: '2026-12-01T08:10:00+02:00');
        await h.send([seen, unseen]);
        final reopen = await h.one(
          cmd('payment.reopen', {
            'studentId': studentA,
            'month': '2026-12',
            'seenCollected': '100.00',
            'seenEventIds': [seen.commandId.toUpperCase()],
          }, clientTs: '2026-12-01T08:20:00+02:00'),
        );
        expect(reopen.data!['collected'], '0.00');
        expect(reopen.data!['status'], 'pending');
        final row = h.fake.sync.row('invoices', inv)!;
        expect(row['lastReopenTs'], '2026-12-01T06:20:00.000Z');
        final voided = h.fake.sync
            .rows('money_conflicts')
            .singleWhere((c) => c['kind'] == 'voided_payment');
        expect(voided['eventIds'], [unseen.commandId]);
        expect(voided['amount'], '30.00');

        // A payment at or after lastReopenTs counts (effectiveTs >= lastReopenTs).
        final after = await h.one(
          pay('40.00', clientTs: '2026-12-01T08:20:00+02:00'),
        );
        expect(after.data!['collected'], '40.00');
        expect(after.data!['status'], 'partial');

        // Restoring the voided payment re-adds it as a server-stamped restore event.
        final resolve = await h.one(
          cmd('money_conflict.resolve', {
            'id': voided['id'],
            'action': 'restore_payment',
          }),
        );
        expect(resolve.data!['resolution'], 'payment_restored');
        final restoreIds = (resolve.data!['restoredPaymentEventIds'] as List)
            .cast<String>();
        expect(restoreIds, [
          restoreEventId(resolve.commandId, unseen.commandId),
        ]);
        expect(h.fake.sync.row('invoices', inv)!['collected'], '70.00');
        final again = await h.one(
          cmd('money_conflict.resolve', {
            'id': voided['id'],
            'action': 'acknowledge',
          }),
        );
        expect(again.code, 'conflict_not_open');
      },
    );

    test('invoice.cancel with money on it is invoice_has_payments', () async {
      await h.send([pay('10.00')]);
      final r = await h.one(
        cmd('invoice.cancel', {'studentId': studentA, 'month': '2026-12'}),
      );
      expect(r.code, 'invoice_has_payments');
      final ok = await h.one(
        cmd('invoice.cancel', {'studentId': studentB, 'month': '2026-12'}),
      );
      expect(ok.code, 'not_found');
    });

    test(
      'overpayment acknowledged stays resolved while the amount does not grow',
      () async {
        await h.send([pay('200.00')]);
        final c = h.fake.sync.rows('money_conflicts').single;
        final r = await h.one(
          cmd('money_conflict.resolve', {
            'id': c['id'],
            'action': 'acknowledge',
          }),
        );
        expect(r.data!['resolution'], 'acknowledged');
        expect(
          h.fake.sync.row(
            'money_conflicts',
            c['id'] as String,
          )!['acknowledgedAmount'],
          '50.00',
        );
        await h.send([pay('5.00')]);
        final open = h.fake.sync
            .rows('money_conflicts')
            .where((x) => x['status'] == 'open');
        expect(open.single['amount'], '55.00');
      },
    );
  });

  group('feed', () {
    test(
      'compacted: two patches of one student give one entry at the latest seq',
      () async {
        final h = await Harness.start();
        await h.one(cmd('student.create', studentCreate(studentA)));
        await h.one(
          cmd('student.patch', {
            'id': studentA,
            'fields': {'name': 'أ'},
          }),
        );
        final last = await h.send([
          cmd('student.patch', {
            'id': studentA,
            'fields': {'name': 'ب'},
          }),
        ]);
        final feed = await h.pullAll();
        final students = feed.where((c) => c.entity == 'students').toList();
        expect(students, hasLength(1));
        expect(students.single.seq, last.seq);
        expect(students.single.data!['name'], 'ب');
        final page = await h.sync.changes(after: 0);
        expect(page.next, h.fake.sync.head);
        expect(page.hasMore, isFalse);
      },
    );

    test('limit pages with hasMore and next = last seq', () async {
      final h = await Harness.start();
      for (final id in [studentA, studentB]) {
        h.fake.seedEntity('students', {'id': id, 'name': 'x'});
      }
      final p1 = await h.sync.changes(after: 0, limit: 1);
      expect(p1.hasMore, isTrue);
      expect(p1.next, p1.changes.single.seq);
      final p2 = await h.sync.changes(after: p1.next, limit: 1);
      expect(p2.changes.single.seq, greaterThan(p1.next));
    });

    test(
      '409 cursor_ahead: after > head, and once after resetServer()',
      () async {
        final h = await Harness.start();
        h.fake.seedEntity('students', {'id': studentA, 'name': 'x'});
        final head = h.fake.sync.head;
        await expectLater(
          h.sync.changes(after: head + 1),
          throwsA(isA<CursorAheadException>()),
        );
        h.fake.resetServer();
        expect(
          (await h.sync.changes(after: 0)).changes,
          isNotEmpty,
          reason: 'cursor 0 is never ahead',
        );
        await expectLater(
          h.sync.changes(after: head),
          throwsA(isA<CursorAheadException>()),
        );
        expect((await h.sync.changes(after: head)).changes, isEmpty);
      },
    );

    test(
      'permsKey: derived from role+perms, setPermsKey overrides; entities filtered',
      () async {
        final fake = FakeApi(clock: fixedNow);
        fake.addStaff(
          email: 'cashier@mudarris.test',
          password: 'cashier-pass',
          role: 'cashier',
          perms: const ['view_students', 'collect_payments'],
        );
        final owner = await Harness.start(fake: fake);
        final cashier = await Harness.start(
          fake: fake,
          email: 'cashier@mudarris.test',
          password: 'cashier-pass',
        );
        fake.seedEntity('students', {'id': studentA, 'name': 'x'});
        fake.seedEntity('groups', {'id': groupA, 'name': 'g'});
        await owner.one(
          cmd('attendance.mark', {
            'studentId': studentA,
            'groupId': groupA,
            'date': '2026-12-01',
            'status': 'late',
          }),
        );
        final o = await owner.sync.changes(after: 0);
        final c = await cashier.sync.changes(after: 0);
        expect(o.changes.map((x) => x.entity), contains('attendance'));
        expect(c.changes.map((x) => x.entity), isNot(contains('attendance')));
        expect(c.changes.map((x) => x.entity), contains('students'));
        expect(c.changes.map((x) => x.entity), contains('teacher_profiles'));
        expect(c.next, o.next, reason: 'next is the head even when filtered');
        expect(o.permsKey, isNot(c.permsKey));
        fake.setPermsKey('k2');
        expect((await owner.sync.changes(after: 0)).permsKey, 'k2');
      },
    );

    test(
      'every row the fake emits decodes with the Task 5 feed models',
      () async {
        final h = await Harness.start();
        h.fake.seedEntity('pending_registrations', {
          'id': '0193a1b2-0000-7000-8000-000000000c01',
          'name': 'طالب جديد',
        });
        await h.send([
          cmd('group.create', {
            'id': groupA,
            'name': 'g',
            'subject': 's',
            'stage': 'secondary',
            'gradeYear': '1st_secondary',
          }),
          cmd('student.create', {
            ...studentCreate(studentA),
            'groupId': groupA,
          }),
          cmd('payment.record', {
            'studentId': studentA,
            'month': '2026-12',
            'amount': '999.00',
          }),
          cmd('profile.patch', {
            'fields': {
              'siblingDiscountPercent': 12.5,
              'billDay': 5,
              'displayName': 'أ. سامي',
            },
          }),
          cmd('teacher_link.set', {
            'platform': 'youtube',
            'url': 'https://youtube.com/x',
          }),
          cmd('lesson.create', {
            'id': newId(),
            'subject': 's',
            'stage': 'secondary',
            'name': 'L1',
          }),
          cmd('question.create', {
            'id': newId(),
            'subject': 's',
            'stage': 'secondary',
            'type': 'essay',
            'difficulty': 'easy',
            'text': 'اشرح',
          }),
          cmd('exam.create', {
            'id': examA,
            'kind': 'online',
            'groupId': groupA,
            'title': 't',
            'subject': 's',
            'examDate': '2026-12-05',
            'durationMinutes': 30,
          }),
          cmd('exam_result.submit', {
            'examId': examA,
            'studentId': studentA,
            'attempt': 0,
            'revision': 0,
            'status': 'in_progress',
            'answers': [],
            'startedAt': '2026-12-05T10:00:00+02:00',
          }),
          cmd('homework.mark', {
            'studentId': studentA,
            'groupId': groupA,
            'date': '2026-12-01',
            'status': 'late',
          }),
        ]);
        final feed = await h.pullAll();
        expect(
          feed.map((c) => c.entity).toSet(),
          containsAll(<String>[
            'students',
            'groups',
            'invoices',
            'payment_events',
            'student_credits',
            'money_conflicts',
            'teacher_profiles',
            'teacher_links',
            'lessons',
            'question_bank',
            'exams',
            'exam_results',
            'homework',
            'pending_registrations',
          ]),
        );
        for (final c in feed.where((c) => c.op == ChangeOp.upsert)) {
          expect(
            () => decodeFeedRow(c.entity, c.data!),
            returnsNormally,
            reason: c.entity,
          );
        }
        final profile = feed
            .singleWhere((c) => c.entity == 'teacher_profiles')
            .data!;
        expect(profile['id'], FakeApi.tenantId);
        expect(profile['displayName'], 'أ. سامي');
        expect(profile['billing']['siblingDiscountPercent'], '12.50');
        expect(profile['billing']['billDay'], 5);
      },
    );
  });

  group('contract commands used by later tasks', () {
    test(
      'pending_registration.convert creates the student and deletes the registration',
      () async {
        final h = await Harness.start();
        const reg = '0193a1b2-0000-7000-8000-000000000c01';
        h.fake.seedEntity('pending_registrations', {'id': reg, 'name': 'طالب'});
        final r = await h.one(
          cmd('pending_registration.convert', {
            'id': reg,
            'student': {'name': 'طالب جديد', 'parentPhone': '01112345678'},
          }),
        );
        expect(r.status, CommandStatus.applied);
        final student = h.fake.sync.row('students', r.entityId!)!;
        expect(student['name'], 'طالب جديد');
        expect(isCardCode(student['cardCode'] as String), isTrue);
        expect(h.fake.sync.row('pending_registrations', reg), isNull);
        final missing = await h.one(
          cmd('pending_registration.dismiss', {'id': reg}),
        );
        expect(missing.code, 'not_found');
      },
    );

    test(
      'lesson.create on an existing natural key answers data.canonicalId',
      () async {
        final h = await Harness.start();
        final l1 = newId();
        final l2 = newId();
        await h.one(
          cmd('lesson.create', {
            'id': l1,
            'subject': 'Math',
            'stage': 'primary',
            'name': 'Fractions',
          }),
        );
        final r = await h.one(
          cmd('lesson.create', {
            'id': l2,
            'subject': 'math',
            'stage': 'primary',
            'name': 'FRACTIONS',
          }),
        );
        expect(r.entityId, l1);
        expect(r.data, {'canonicalId': l1});
        final p = await h.one(
          cmd('lesson.patch', {
            'id': l2,
            'fields': {'sortOrder': 3},
          }),
        );
        expect(p.entityId, l1);
        expect(h.fake.sync.row('lessons', l1)!['sortOrder'], 3);
        expect(h.fake.sync.row('lessons', l2), isNull);
      },
    );

    test(
      'exam.set_status follows the transition table; exam_result.submit stores and bumps',
      () async {
        final h = await Harness.start();
        h.fake.seedEntity('groups', {'id': groupA, 'name': 'g'});
        h.fake.seedEntity('students', {'id': studentA, 'name': 's'});
        await h.one(
          cmd('exam.create', {
            'id': examA,
            'kind': 'online',
            'groupId': groupA,
            'title': 't',
            'subject': 's',
            'examDate': '2026-12-05',
            'durationMinutes': 30,
          }),
        );
        final bad = await h.one(
          cmd('exam.set_status', {'examId': examA, 'status': 'running'}),
        );
        expect(bad.code, 'invalid_transition');
        final ok = await h.send([
          cmd('exam.set_status', {'examId': examA, 'status': 'ready'}),
          cmd('exam.set_status', {'examId': examA, 'status': 'running'}),
        ]);
        expect(
          ok.results.map((x) => x.status),
          everyElement(CommandStatus.applied),
        );
        expect(h.fake.sync.row('exams', examA)!['status'], 'running');

        final payload = {
          'examId': examA,
          'studentId': studentA,
          'attempt': 0,
          'revision': 1,
          'status': 'submitted',
          'answers': [
            {
              'questionId': '0193a1b2-0000-7000-8000-00000000a002',
              'selectedOption': 1,
            },
            {
              'questionId': '0193a1b2-0000-7000-8000-00000000a001',
              'selectedOption': 0,
            },
          ],
          'startedAt': '2026-12-05T10:00:00+02:00',
        };
        final s1 = await h.send([cmd('exam_result.submit', payload)]);
        expect(s1.results.single.entityId, examResultId(examA, studentA));
        expect(s1.results.single.data!['status'], 'submitted');
        final row = h.fake.sync.row(
          'exam_results',
          examResultId(examA, studentA),
        )!;
        expect((row['answers'] as List).map((a) => a['questionId']), [
          '0193a1b2-0000-7000-8000-00000000a001',
          '0193a1b2-0000-7000-8000-00000000a002',
        ]);
        final dup = await h.send([cmd('exam_result.submit', payload)]);
        expect(dup.results.single.data, {'duplicate': true});
        expect(dup.seq, s1.seq);
        final stale = await h.send([
          cmd('exam_result.submit', {
            ...payload,
            'revision': 0,
            'status': 'in_progress',
          }),
        ]);
        expect(
          h.fake.sync.row(
            'exam_results',
            examResultId(examA, studentA),
          )!['status'],
          'submitted',
        );
        expect(stale.results.single.status, CommandStatus.applied);
        expect(h.fake.sync.submissions(examA, studentA), hasLength(2));
      },
    );

    test('teacher_link set/delete and profile.patch', () async {
      final h = await Harness.start();
      final a = await h.one(
        cmd('teacher_link.set', {
          'platform': 'facebook',
          'url': 'https://fb.com/a',
        }),
      );
      final b = await h.one(
        cmd('teacher_link.set', {
          'platform': 'facebook',
          'url': 'https://fb.com/b',
        }),
      );
      expect(b.entityId, a.entityId);
      expect(
        h.fake.sync.row('teacher_links', a.entityId!)!['url'],
        'https://fb.com/b',
      );
      await h.one(cmd('teacher_link.delete', {'platform': 'facebook'}));
      expect(h.fake.sync.row('teacher_links', a.entityId!), isNull);
      final gone = await h.one(
        cmd('teacher_link.delete', {'platform': 'facebook'}),
      );
      expect(gone.code, 'not_found');
      final p = await h.one(
        cmd('profile.patch', {
          'fields': {'siblingDiscountPercent': 12.345},
        }),
      );
      expect(p.code, 'validation_failed');
    });
  });

  group('WebSocket nudge', () {
    test(
      'socket head follows the feed; a batch pushes changes; only live access tokens',
      () async {
        final fake = await FakeApi.start(clock: fixedNow);
        addTearDown(fake.close);
        final h = await Harness.start(fake: fake);
        final socket = fake.socket!;
        final heads = <int>[];
        // The fake socket listens on loopback; point the client at it.
        final ws = SyncSocket(
          wsUrl: socket.url,
          accessToken: h.session.tokens.accessToken,
          refresh: () async => await h.session.tokens.refreshAfter401() != null,
        );
        final sub = ws.heads.listen(heads.add);
        await ws.start();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        final r = await h.send([
          cmd('student.create', studentCreate(studentA)),
        ]);
        expect(socket.head, r.seq);
        for (var i = 0; i < 50 && !heads.contains(r.seq); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        expect(heads, contains(r.seq));
        expect(
          socket.acceptToken((await h.session.tokens.accessToken())!),
          isTrue,
        );
        expect(socket.acceptToken('forged'), isFalse);
        await ws.stop();
        await sub.cancel();
      },
    );
  });

  group('REST', () {
    late Harness h;
    setUp(() async {
      h = await Harness.start();
      h.fake.seedEntity('students', {'id': studentA, 'name': 'يوسف'});
    });

    test('access codes show/rotate; devices list/revoke', () async {
      final api = AccessCodesApi(h.api);
      final codes = await api.show(studentA);
      expect(normalizeAccessCode(codes.parent), isNotNull);
      final rotated = await api.rotate(studentA, AccessScope.parent);
      expect(rotated, isNot(codes.parent));
      expect((await api.show(studentA)).parent, rotated);
      final dev = h.fake.seedFamilyDevice(
        studentA,
        scope: AccessScope.student,
        deviceName: 'Pixel',
      );
      final list = await api.devices(studentA);
      expect(list.single.deviceName, 'Pixel');
      await api.revokeDevice(studentA, dev);
      expect((await api.devices(studentA)).single.isRevoked, isTrue);
      await expectLater(
        api.revokeDevice(studentA, dev),
        throwsA(isA<ApiException>().having((e) => e.status, 'status', 404)),
      );
      await expectLater(
        api.show(studentB),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'not_found')),
      );
    });

    test('staff list/create/update', () async {
      final api = StaffApi(h.api);
      final created = await api.create(
        email: 'a@mudarris.test',
        displayName: 'A',
        role: 'assistant',
        permissions: const ['view_students'],
      );
      expect(created.initialPassword, isNotEmpty);
      await expectLater(
        api.create(
          email: 'a@mudarris.test',
          displayName: 'A',
          role: 'assistant',
        ),
        throwsA(
          isA<ApiException>().having((e) => e.code, 'code', 'email_taken'),
        ),
      );
      final list = await api.list();
      expect(
        list.map((m) => m.email),
        containsAll([FakeApi.ownerEmail, 'a@mudarris.test']),
      );
      final again = await api.newPassword(created.id);
      expect(again.initialPassword, isNot(created.initialPassword));
      await expectLater(
        api.newPassword(FakeApi.ownerId),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'forbidden')),
      );
      final updated = await api.update(created.id, status: 'disabled');
      expect(updated.status, 'disabled');
      await expectLater(
        api.update(FakeApi.ownerId, role: 'cashier'),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'forbidden')),
      );
      final s = await h.fake
          .signIn(email: 'a@mudarris.test', password: again.initialPassword)
          .then<Object?>((v) => v, onError: (Object e) => e);
      expect(
        s,
        isA<ApiException>().having(
          (e) => e.code,
          'code',
          'invalid_credentials',
        ),
      );
    });

    test('alerts list/seen', () async {
      final a1 = h.fake.addAlert(
        kind: 'pending_registration',
        title: 't1',
        body: 'b1',
      );
      final a2 = h.fake.addAlert(
        kind: 'pending_registration',
        title: 't2',
        body: 'b2',
      );
      final api = AlertsApi(h.api);
      final page = await api.list(limit: 1);
      expect(page.items.single.id, a2);
      expect(page.unseen, 2);
      expect(page.next, a2);
      expect((await api.list(before: page.next)).items.single.id, a1);
      await api.seen(a2);
      expect((await api.list()).unseen, 0);
    });

    test(
      'lan secret: v1 on first GET; rotate keeps previous for 24 h; blind without run_exams',
      () async {
        final files = ExamFilesApi(h.api);
        final s1 = await files.lanSecret();
        expect(s1.current.version, 1);
        expect(s1.current.secret, hasLength(43));
        expect(s1.previous, isNull);
        final s2 = await files.rotateLanSecret();
        expect(s2.current.version, 2);
        expect(s2.previous!.secret, s1.current.secret);
        expect(s2.previous!.validUntil, '2026-12-02T10:00:00.000Z');

        h.fake.addStaff(
          email: 'set@mudarris.test',
          password: 'settings-pass',
          role: 'assistant',
          perms: const ['manage_settings'],
        );
        final other = await h.fake.signIn(
          email: 'set@mudarris.test',
          password: 'settings-pass',
        );
        final blind = await ExamFilesApi(other.api).rotateLanSecret();
        expect(blind.current.version, 3);
        expect(blind.hasSecrets, isFalse);
        await expectLater(
          ExamFilesApi(other.api).lanSecret(),
          throwsA(isA<ApiException>().having((e) => e.status, 'status', 403)),
        );
      },
    );

    test(
      'questions-url serves the file through a signed URL on the same client',
      () async {
        final files = ExamFilesApi(h.api);
        await expectLater(
          files.questionsUrl(examA),
          throwsA(isA<ApiException>().having((e) => e.status, 'status', 404)),
        );
        final hash = h.fake.setExamFile(examA, 'questions', [
          {'id': 'q1', 'position': 0, 'type': 'mcq', 'imageId': 'img-1'},
        ]);
        final signed = await files.questionsUrl(examA);
        expect(signed.hash, hash);
        final body = await h.fake.client.get(Uri.parse(signed.url));
        expect(body.statusCode, 200);
        expect(body.bodyBytes, hasLength(signed.bytes));
        final file =
            jsonDecode(utf8.decode(body.bodyBytes)) as Map<String, dynamic>;
        expect(file['hash'], hash);
        final withoutHash = Map.of(file)..remove('hash');
        expect(
          sha256.convert(utf8.encode(canonicalJson(withoutHash))).toString(),
          hash,
        );

        h.fake.setExamImage(examA, 'questions', 'img-1', [1, 2, 3]);
        final imgs = await files.imageUrls(examA, ExamFileSet.questions, [
          'img-1',
          'img-x',
        ]);
        expect(imgs.unknown, ['img-x']);
        final img = await h.fake.client.get(Uri.parse(imgs.items.single.url));
        expect(img.bodyBytes, [1, 2, 3]);
      },
    );

    test('answer-photo and bank-image uploads go to a PUT sink', () async {
      h.fake.seedEntity('exams', {
        'id': examA,
        'groupId': groupA,
        'title': 't',
      });
      final files = ExamFilesApi(h.api);
      final urls = await files.answerPhotoUploadUrls(examA, [
        const AnswerPhotoUpload(
          studentId: studentA,
          photoId: '0193a1b2-0000-7000-8000-00000000f001',
          contentType: 'image/jpeg',
          bytes: 4,
        ),
      ]);
      final u = urls.single;
      final put = await h.fake.client.put(
        Uri.parse(u.url),
        headers: u.headers,
        body: [9, 9, 9, 9],
      );
      expect(put.statusCode, 200);
      expect(h.fake.uploads.values.single, [9, 9, 9, 9]);
      final wrongSize = await h.fake.client.put(
        Uri.parse(u.url),
        headers: u.headers,
        body: [1],
      );
      expect(wrongSize.statusCode, 403);

      final bank = await files.bankImageUploadUrls([
        const BankImageUpload(
          imageId: 'b1',
          contentType: 'image/png',
          bytes: 2,
        ),
      ]);
      await h.fake.client.put(
        Uri.parse(bank.single.url),
        headers: bank.single.headers,
        body: [7, 7],
      );
      expect(h.fake.uploads, hasLength(2));
    });

    test('reports/money, profile + slug, push token', () async {
      await h.send([
        cmd('payment.record', {
          'studentId': studentA,
          'month': '2026-12',
          'amount': '10.00',
        }),
      ]);
      final report = await ReportsApi(h.api).money('2026-12');
      expect(
        report.collected,
        Money.parse('0.00'),
        reason: 'net 0.00: excess is credit',
      );
      expect(report.creditTotal, Money.parse('10.00'));
      expect(report.counts.paid, 1);

      final profile = ProfileApi(h.api);
      expect((await profile.get()).slug, isNull);
      expect(await profile.setSlug('ahmed-sami'), 'ahmed-sami');
      expect((await profile.get()).slug, 'ahmed-sami');
      h.fake.takenSlugs.add('taken');
      await expectLater(
        profile.setSlug('taken'),
        throwsA(
          isA<ApiException>().having((e) => e.code, 'code', 'slug_taken'),
        ),
      );

      final devices = DevicesApi(h.api);
      await devices.putPushToken('fcm-x', deviceName: 'phone');
      expect(h.fake.pushTokensOf(FakeApi.ownerId), {'fcm-x'});
      await devices.deletePushToken('fcm-x');
      expect(h.fake.pushTokensOf(FakeApi.ownerId), isEmpty);
    });

    test('unknown route is 404 not_found', () async {
      await expectLater(
        h.api.send('GET', '/nope'),
        throwsA(isA<ApiException>().having((e) => e.status, 'status', 404)),
      );
      expect(h.fake.requests.last, 'GET /nope');
    });
  });

  group('fix round 1: invoice seeding', () {
    test(
      'a partly-paid seeded invoice, then more collected: totals stay right',
      () async {
        final h = await Harness.start();
        h.fake.seedEntity('students', {'id': studentA, 'name': 'يوسف'});
        final inv = h.fake.seedEntity('invoices', {
          'id': invoiceId(studentA, '2026-12'),
          'studentId': studentA,
          'month': '2026-12',
          'net': '300.00',
        });
        final eventId = h.fake.seedPayment(studentA, '2026-12', '100.00');
        expect(h.fake.sync.row('payment_events', eventId)!['amount'], '100.00');
        var row = h.fake.sync.row('invoices', inv)!;
        expect(
          [row['collected'], row['remaining'], row['status']],
          ['100.00', '200.00', 'partial'],
        );
        final r = await h.one(
          cmd('payment.record', {
            'studentId': studentA,
            'month': '2026-12',
            'amount': '250.00',
          }),
        );
        expect(r.data, {
          'status': 'paid',
          'collected': '350.00',
          'remaining': '0.00',
          'overpaid': '50.00',
        });
        expect(
          h.fake.sync.row('student_credits', studentA)!['balance'],
          '50.00',
        );
        // The seeded payment is in the feed like any other event.
        final feed = await h.pullAll();
        expect(
          feed.where((c) => c.entity == 'payment_events').map((c) => c.id),
          contains(eventId),
        );
      },
    );

    test('derived money cannot be seeded directly', () {
      final fake = FakeApi();
      fake.seedEntity('students', {'id': studentA, 'name': 'x'});
      final base = {
        'id': invoiceId(studentA, '2026-12'),
        'studentId': studentA,
        'month': '2026-12',
        'net': '300.00',
      };
      expect(
        () => fake.seedEntity('invoices', {...base, 'collected': '100.00'}),
        throwsArgumentError,
      );
      expect(
        () => fake.seedEntity('invoices', {...base, 'status': 'paid'}),
        throwsArgumentError,
      );
      for (final e in [
        'payment_events',
        'student_credits',
        'money_conflicts',
      ]) {
        expect(() => fake.seedEntity(e, {'id': newId()}), throwsArgumentError);
      }
      // Values consistent with an empty event set are fine (cancelled included).
      fake.seedEntity('invoices', {
        ...base,
        'collected': '0',
        'status': 'pending',
      });
      fake.seedEntity('invoices', {
        ...base,
        'id': invoiceId(studentA, '2026-11'),
        'month': '2026-11',
        'status': 'cancelled',
      });
      expect(
        fake.sync.row('invoices', invoiceId(studentA, '2026-11'))!['remaining'],
        '0.00',
      );
      expect(
        () => fake.seedPayment(studentB, '2026-12', '10.00'),
        throwsStateError,
      );
    });
  });

  group('fix round 1: money ledger', () {
    late Harness h;
    const nov = '2026-11';
    const dec = '2026-12';

    Command pay(String month, String amount, {String clientTs = ts}) => cmd(
      'payment.record',
      {'studentId': studentA, 'month': month, 'amount': amount},
      clientTs: clientTs,
    );

    setUp(() async {
      h = await Harness.start();
      h.fake.seedEntity('students', {'id': studentA, 'name': 'يوسف'});
      for (final (m, net) in [(nov, '100.00'), (dec, '30.00')]) {
        h.fake.seedEntity('invoices', {
          'id': invoiceId(studentA, m),
          'studentId': studentA,
          'month': m,
          'net': net,
        });
      }
    });

    test(
      'credit.apply: insufficient_credit, exceeds_remaining, then a counted credit event',
      () async {
        await h.one(pay(nov, '150.00')); // 50.00 credit
        final tooMuch = await h.one(
          cmd('credit.apply', {
            'studentId': studentA,
            'month': dec,
            'amount': '60.00',
          }),
        );
        expect(tooMuch.code, 'insufficient_credit');
        final over = await h.one(
          cmd('credit.apply', {
            'studentId': studentA,
            'month': dec,
            'amount': '40.00',
          }),
        );
        expect(over.code, 'exceeds_remaining');
        final ok = await h.one(
          cmd('credit.apply', {
            'studentId': studentA,
            'month': dec,
            'amount': '30.00',
          }),
        );
        expect(ok.entityId, invoiceId(studentA, dec));
        expect(ok.data, {
          'status': 'paid',
          'collected': '30.00',
          'remaining': '0.00',
          'overpaid': '0.00',
          'counted': true,
        });
        final event = h.fake.sync.row('payment_events', ok.commandId)!;
        expect(
          [event['kind'], event['amount'], event['invoiceId']],
          ['credit', '30.00', invoiceId(studentA, dec)],
        );
        expect(
          h.fake.sync.row('student_credits', studentA)!['balance'],
          '20.00',
        );
      },
    );

    test(
      'credit.refund: insufficient_credit, then a student-level refund event',
      () async {
        await h.one(pay(nov, '120.00')); // 20.00 credit
        final no = await h.one(
          cmd('credit.refund', {'studentId': studentA, 'amount': '25.00'}),
        );
        expect(no.code, 'insufficient_credit');
        final ok = await h.one(
          cmd('credit.refund', {
            'studentId': studentA,
            'amount': '20.00',
            'note': 'نقدي',
          }),
        );
        expect(ok.entityId, studentA);
        expect(ok.data, {'balance': '0.00'});
        final e = h.fake.sync.row('payment_events', ok.commandId)!;
        expect(
          [e['kind'], e['invoiceId'], e['month'], e['note']],
          ['refund', null, null, 'نقدي'],
        );
      },
    );

    test(
      'a reopen under spent credit opens credit_overdrawn for the deficit',
      () async {
        final p = pay(nov, '150.00', clientTs: '2026-12-01T08:00:00+02:00');
        await h.send([p]);
        await h.one(
          cmd('credit.apply', {
            'studentId': studentA,
            'month': dec,
            'amount': '30.00',
          }),
        );
        await h.one(
          cmd('payment.reopen', {
            'studentId': studentA,
            'month': nov,
            'seenCollected': '150.00',
            'seenEventIds': [p.commandId],
          }, clientTs: '2026-12-01T08:30:00+02:00'),
        );
        expect(
          h.fake.sync.row('student_credits', studentA)!['balance'],
          '-30.00',
        );
        final c = h.fake.sync
            .rows('money_conflicts')
            .singleWhere((x) => x['kind'] == 'credit_overdrawn');
        expect(
          [c['amount'], c['invoiceId'], c['status']],
          ['30.00', null, 'open'],
        );
        final ack = await h.one(
          cmd('money_conflict.resolve', {
            'id': c['id'],
            'action': 'acknowledge',
          }),
        );
        expect(ack.data!['resolution'], 'acknowledged');
        expect(
          h.fake.sync.row(
            'money_conflicts',
            c['id'] as String,
          )!['acknowledgedAmount'],
          '30.00',
        );
      },
    );

    test(
      'invoice.adjust: net_would_be_negative, then adjustmentsTotal, net and a manual row',
      () async {
        final neg = await h.one(
          cmd('invoice.adjust', {
            'studentId': studentA,
            'month': nov,
            'delta': '-200.00',
            'reason': 'خصم',
          }),
        );
        expect(neg.code, 'net_would_be_negative');
        final zero = await h.one(
          cmd('invoice.adjust', {
            'studentId': studentA,
            'month': nov,
            'delta': '0.00',
            'reason': 'x',
          }),
        );
        expect(zero.code, 'validation_failed');
        await h.one(pay(nov, '60.00'));
        final ok = await h.one(
          cmd('invoice.adjust', {
            'studentId': studentA,
            'month': nov,
            'delta': '-40.00',
            'reason': 'خصم أخوة',
          }),
        );
        expect(ok.data, {
          'status': 'paid',
          'collected': '60.00',
          'remaining': '0.00',
          'overpaid': '0.00',
        });
        final inv = h.fake.sync.row('invoices', invoiceId(studentA, nov))!;
        expect([inv['adjustmentsTotal'], inv['net']], ['-40.00', '60.00']);
        final adj = h.fake.sync.rows('invoice_adjustments').single;
        expect(
          [
            adj['kind'],
            adj['delta'],
            adj['note'],
            adj['status'],
            adj['reason'],
          ],
          ['manual', '-40.00', 'خصم أخوة', 'confirmed', 'manual'],
        );
        final missing = await h.one(
          cmd('invoice.adjust', {
            'studentId': studentA,
            'month': '2026-10',
            'delta': '5.00',
            'reason': 'x',
          }),
        );
        expect(missing.code, 'not_found');
      },
    );

    test(
      'invoice.add_extra: a named amount on the month, taken off again once',
      () async {
        final add = cmd('invoice.add_extra', {
          'studentId': studentA,
          'month': nov,
          'title': ' ملزمة ',
          'amount': '60.00',
        });
        final ok = await h.one(add);
        expect(ok.data, {
          'status': 'pending',
          'collected': '0.00',
          'remaining': '160.00',
          'overpaid': '0.00',
          'extraId': add.commandId,
        });
        final row = InvoiceAdjustmentRow.fromJson(
          h.fake.sync.rows('invoice_adjustments').single,
        );
        expect(
          (row.id, row.title, row.note, row.delta.toWire(), row.status),
          (add.commandId, 'ملزمة', null, '60.00', AdjustmentStatus.confirmed),
        );
        for (var i = 0; i < 2; i++) {
          final off = await h.one(
            cmd('invoice.remove_extra', {'id': add.commandId}),
          );
          expect(off.data!['remaining'], '100.00');
        }
        expect(
          h.fake.sync.rows('invoice_adjustments').single['status'],
          'dismissed',
        );

        await h.one(
          cmd('invoice.cancel', {'studentId': studentA, 'month': nov}),
        );
        final gone = await h.one(
          cmd('invoice.add_extra', {
            'studentId': studentA,
            'month': nov,
            'title': 'كتاب',
            'amount': '60.00',
          }),
        );
        expect(gone.code, 'invoice_cancelled');
      },
    );

    test(
      'invoice_adjustment.confirm/dismiss decide only open proposals',
      () async {
        final inv = invoiceId(studentA, nov);
        String proposal(String gross) =>
            h.fake.seedEntity('invoice_adjustments', {
              'id': newId(),
              'invoiceId': inv,
              'studentId': studentA,
              'month': nov,
              'proposedGross': gross,
              'proposedDiscount': '0.00',
              'delta': '50.00',
            });
        final a = proposal('150.00');
        final ok = await h.one(cmd('invoice_adjustment.confirm', {'id': a}));
        expect(ok.entityId, a);
        expect(ok.data!['invoiceId'], inv);
        expect(ok.data!['remaining'], '150.00');
        expect(h.fake.sync.row('invoices', inv)!['net'], '150.00');
        expect(
          h.fake.sync.row('invoice_adjustments', a)!['status'],
          'confirmed',
        );
        expect(
          (await h.one(cmd('invoice_adjustment.dismiss', {'id': a}))).code,
          'adjustment_not_open',
        );
        final b = proposal('500.00');
        await h.one(cmd('invoice_adjustment.dismiss', {'id': b}));
        expect(
          h.fake.sync.row('invoice_adjustments', b)!['status'],
          'dismissed',
        );
        expect(h.fake.sync.row('invoices', inv)!['net'], '150.00');
        await h.one(
          cmd('invoice.adjust', {
            'studentId': studentA,
            'month': nov,
            'delta': '-100.00',
            'reason': 'x',
          }),
        );
        final c = proposal('20.00');
        expect(
          (await h.one(cmd('invoice_adjustment.confirm', {'id': c}))).code,
          'net_would_be_negative',
        );
        expect(
          (await h.one(
            cmd('invoice_adjustment.confirm', {'id': newId()}),
          )).code,
          'not_found',
        );
      },
    );

    test(
      'billing_calendar.set: a row, used for new invoices; 100 deletes it',
      () async {
        h.fake.seedEntity('groups', {
          'id': groupA,
          'name': 'g',
          'pricePerMonth': '250.00',
        });
        h.fake.seedEntity('students', {
          'id': studentB,
          'name': 'b',
          'groupId': groupA,
        });
        final r = await h.one(
          cmd('billing_calendar.set', {'month': '2027-01', 'percent': 50}),
        );
        expect(r.entityId, calendarRowId('2027-01'));
        expect(r.data!['percent'], 50);
        expect(h.fake.sync.row('billing_calendar', calendarRowId('2027-01')), {
          'id': calendarRowId('2027-01'),
          'month': '2027-01',
          'percent': 50,
        });
        final created = await h.one(
          cmd('invoice.create', {'studentId': studentB, 'month': '2027-01'}),
        );
        expect(
          h.fake.sync.row('invoices', created.entityId!)!['net'],
          '125.00',
        );
        expect(
          (await h.one(
            cmd('billing_calendar.set', {'month': '2027-02', 'percent': 50.5}),
          )).code,
          'validation_failed',
        );
        await h.one(
          cmd('billing_calendar.set', {'month': '2027-01', 'percent': 100}),
        );
        final feed = await h.pullAll();
        expect(
          feed.singleWhere((c) => c.entity == 'billing_calendar').op,
          ChangeOp.delete,
        );
        for (final c in feed.where((c) => c.op == ChangeOp.upsert)) {
          expect(
            () => decodeFeedRow(c.entity, c.data!),
            returnsNormally,
            reason: c.entity,
          );
        }
      },
    );
  });

  group('fix round 1: payload schemas', () {
    test(
      'unmodelled commands are validated against their strict schema',
      () async {
        final h = await Harness.start();
        final grade = {
          'examId': examA,
          'studentId': studentA,
          'questionId': groupA,
          'marks': '4.50',
        };
        final r = await h.send([
          cmd('essay.grade', {...grade, 'extra': true}),
          cmd('essay.grade', {...grade, 'marks': 4.5}),
          cmd('exam.regrade', {
            'examId': examA,
            'questionId': groupA,
            'action': 'set_key',
          }),
          cmd('exam.regrade', {
            'examId': examA,
            'questionId': groupA,
            'action': 'cancel',
            'correctOptions': [1],
          }),
          cmd('exam_result.approve', {'examId': examA, 'studentIds': []}),
          cmd('exam.set_questions', {
            'examId': examA,
            'questions': [
              {'bankQuestionId': groupA},
              {'bankQuestionId': groupA},
            ],
          }),
          cmd('exam_result.record_paper', {
            'examId': examA,
            'studentId': studentA,
            'answers': [
              {'questionId': groupA, 'textAnswer': 'x'},
            ],
          }),
          cmd('essay.grade', grade),
          cmd('exam.regrade', {
            'examId': examA,
            'questionId': groupA,
            'action': 'set_key',
            'acceptedAnswers': ['1/2'],
          }),
        ]);
        expect(r.results.map((x) => x.code), [
          ...List.filled(7, 'validation_failed'),
          null,
          null,
        ]);
      },
    );

    test(
      'nested shapes are strict; validation runs before the permission check',
      () async {
        final fake = FakeApi();
        fake.addStaff(
          email: 'c@mudarris.test',
          password: 'cashier-pass',
          role: 'cashier',
        );
        final owner = await Harness.start(fake: fake);
        final cashier = await Harness.start(
          fake: fake,
          email: 'c@mudarris.test',
          password: 'cashier-pass',
        );
        final r = await owner.send([
          cmd('group.create', {
            'id': groupA,
            'name': 'g',
            'subject': 's',
            'stage': 'primary',
            'gradeYear': '1st_primary',
            'schedule': [
              {'day': 'saturday', 'time': '25:00', 'durationMinutes': 60},
            ],
          }),
          cmd('exam.create', {
            'id': examA,
            'kind': 'online',
            'groupId': groupA,
            'title': 't',
            'subject': 's',
            'examDate': '2026-12-05',
            'durationMinutes': 30,
            'settings': {'shuffle': true},
          }),
          cmd('profile.patch', {'fields': {}}),
          cmd('student.patch', {
            'id': studentA,
            'fields': {'name': 'x', 'cardCode': 'AB12CD34'},
          }),
        ]);
        expect(r.results.map((x) => x.code), everyElement('validation_failed'));
        final bad = await cashier.one(cmd('essay.grade', {'examId': examA}));
        expect(bad.code, 'validation_failed');
        final forbidden = await cashier.one(
          cmd('essay.grade', {
            'examId': examA,
            'studentId': studentA,
            'questionId': groupA,
            'marks': '1.00',
          }),
        );
        expect(forbidden.code, 'forbidden');
      },
    );
  });

  group('fix round 1: transport failure knobs', () {
    test('status failures use the API codes and apply nothing', () async {
      final h = await Harness.start();
      final c = cmd('student.create', studentCreate(studentA));
      h.fake.failNext(route: 'POST /sync/commands', status: 429);
      await expectLater(
        h.send([c]),
        throwsA(
          isA<ApiException>()
              .having((e) => e.status, 'status', 429)
              .having((e) => e.code, 'code', 'rate_limited'),
        ),
      );
      expect(h.fake.sync.row('students', studentA), isNull);
      expect((await h.send([c])).results.single.status, CommandStatus.applied);

      h.fake.failNext(route: '/sync/changes', status: 500);
      await expectLater(
        h.sync.changes(after: 0),
        throwsA(
          isA<ApiException>().having((e) => e.code, 'code', 'internal_error'),
        ),
      );
      h.fake.failNext(route: '/sync/changes', status: 503);
      await expectLater(
        h.sync.changes(after: 0),
        throwsA(isA<ApiException>().having((e) => e.status, 'status', 503)),
      );
      expect((await h.sync.changes(after: 0)).changes, isNotEmpty);

      h.fake.failNext(route: '/staff', status: 400, times: 2);
      for (var i = 0; i < 2; i++) {
        await expectLater(
          StaffApi(h.api).list(),
          throwsA(
            isA<ApiException>().having(
              (e) => e.code,
              'code',
              'validation_failed',
            ),
          ),
        );
      }
      expect(await StaffApi(h.api).list(), isNotEmpty);
      expect(fakeErrorCode(401), 'unauthorized');
    });

    test(
      'a refresh that fails on the wire keeps the session; thrown errors reach the client',
      () async {
        final h = await Harness.start();
        final before = await h.session.tokens.refreshToken();
        h.fake.expireAccess();
        h.fake.failNext(
          route: 'POST /auth/refresh',
          throwError: http.ClientException('reset'),
        );
        await expectLater(h.auth.me(), throwsA(isA<NetworkException>()));
        expect(await h.session.tokens.refreshToken(), before);
        expect((await h.auth.me()).role, 'owner');

        h.fake.failNext(
          route: '/exams/*',
          throwError: TimeoutException('slow'),
        );
        await expectLater(
          ExamFilesApi(h.api).lanSecret(),
          throwsA(
            isA<NetworkException>().having(
              (e) => e.isTimeout,
              'isTimeout',
              isTrue,
            ),
          ),
        );
      },
    );

    test(
      'delay only slows the request; setOffline throws ClientException',
      () async {
        final h = await Harness.start();
        h.fake.failNext(
          route: '/auth/me',
          delay: const Duration(milliseconds: 60),
        );
        final sw = Stopwatch()..start();
        await h.auth.me();
        expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(60));

        h.fake.setOffline(true);
        await expectLater(
          h.fake.client.get(h.fake.baseUrl),
          throwsA(isA<http.ClientException>()),
        );
        await expectLater(
          h.sync.changes(after: 0),
          throwsA(isA<NetworkException>()),
        );
        h.fake.setOffline(false);
        await h.sync.changes(after: 0);
      },
    );
  });

  group('fix round 1: staff presets', () {
    test(
      'POST without permissions uses the preset; a role change resets to it',
      () async {
        final h = await Harness.start();
        final api = StaffApi(h.api);
        final created = await api.create(
          email: 'Cash@Mudarris.test',
          displayName: 'C',
          role: 'cashier',
        );
        expect(created.email, 'cash@mudarris.test');
        var member = (await api.list()).singleWhere((m) => m.id == created.id);
        expect(member.permissions, kFakeRolePresets['cashier']);
        member = await api.update(
          created.id,
          permissions: const ['view_students'],
        );
        expect(member.permissions, ['view_students']);
        member = await api.update(created.id, role: 'cashier');
        expect(member.permissions, [
          'view_students',
        ], reason: 'same role keeps custom');
        member = await api.update(created.id, role: 'assistant');
        expect(member.permissions, kFakeRolePresets['assistant']);
        await expectLater(
          api.create(email: 'x@mudarris.test', displayName: 'x', role: 'owner'),
          throwsA(isA<ApiException>().having((e) => e.status, 'status', 400)),
        );
        await expectLater(
          api.create(
            email: 'x@mudarris.test',
            displayName: 'x',
            role: 'cashier',
            permissions: const ['fly'],
          ),
          throwsA(
            isA<ApiException>().having(
              (e) => e.code,
              'code',
              'validation_failed',
            ),
          ),
        );
      },
    );

    test(
      'assertWithinCaller: a non-owner cannot grant beyond their own permissions',
      () async {
        final h = await Harness.start();
        final hrPerms = ['manage_employees', ...kFakeRolePresets['cashier']!];
        h.fake.addStaff(
          email: 'hr@mudarris.test',
          password: 'hr-password',
          role: 'assistant',
          perms: hrPerms,
        );
        final supervisor = h.fake.addStaff(
          email: 'sup@mudarris.test',
          password: 'sup-password',
          role: 'supervisor',
        );
        final hr = await h.fake.signIn(
          email: 'hr@mudarris.test',
          password: 'hr-password',
        );
        final api = StaffApi(hr.api);
        await expectLater(
          api.create(
            email: 'a@mudarris.test',
            displayName: 'a',
            role: 'supervisor',
          ),
          throwsA(
            isA<ApiException>().having((e) => e.code, 'code', 'forbidden'),
          ),
        );
        final ok = await api.create(
          email: 'b@mudarris.test',
          displayName: 'b',
          role: 'cashier',
        );
        await expectLater(
          api.update(
            ok.id,
            role: 'assistant',
          ), // assistant preset has view_exams
          throwsA(isA<ApiException>().having((e) => e.status, 'status', 403)),
        );
        await expectLater(
          api.update(supervisor, status: 'disabled'),
          throwsA(
            isA<ApiException>().having((e) => e.code, 'code', 'forbidden'),
          ),
        );
        expect(
          (await api.update(ok.id, status: 'disabled')).status,
          'disabled',
        );
      },
    );
  });

  group('fix round 1: clock and time zone', () {
    test('the default clock is fixed and only moves when told', () async {
      final fake = FakeApi();
      expect(fake.now, FakeApi.defaultNow);
      fake.advance(const Duration(minutes: 5));
      expect(fake.now, FakeApi.defaultNow.add(const Duration(minutes: 5)));
      expect(
        () => FakeApi(clock: fixedNow).advance(Duration.zero),
        throwsStateError,
      );

      final h = await Harness.start(fake: fake);
      fake.setExamFile(examA, 'questions', [
        {'id': 'q1'},
      ]);
      final url = Uri.parse(
        (await ExamFilesApi(h.api).questionsUrl(examA)).url,
      );
      expect((await fake.client.get(url)).statusCode, 200);
      fake.advance(const Duration(seconds: 301));
      expect(
        (await fake.client.get(url)).statusCode,
        403,
        reason: 'signed GET TTL 300 s',
      );
    });

    test(
      'Cairo offset follows Egypt DST (last Fri of Apr .. last Thu of Oct)',
      () {
        Duration at(String iso) => fakeCairoOffset(DateTime.parse(iso));
        const two = Duration(hours: 2);
        const three = Duration(hours: 3);
        expect(at('2024-04-25T21:59:59Z'), two);
        expect(at('2024-04-25T22:00:00Z'), three);
        expect(at('2024-10-31T20:59:59Z'), three);
        expect(at('2024-10-31T21:00:00Z'), two);
        expect(at('2026-04-23T22:00:00Z'), three);
        expect(at('2026-10-29T21:00:00Z'), two);
        expect(at('2026-12-01T10:00:00Z'), two);
        expect(
          at('2022-07-01T12:00:00Z'),
          two,
          reason: 'documented: no DST before 2023',
        );
        expect(
          fakeCairoToday(DateTime.parse('2026-07-01T21:30:00Z')),
          DateTime.utc(2026, 7, 2),
        );
      },
    );

    test(
      'the attendance "at most tomorrow" rule uses Cairo summer time',
      () async {
        final fake = FakeApi()..setNow(DateTime.parse('2026-07-01T21:30:00Z'));
        final h = await Harness.start(fake: fake);
        fake.seedEntity('students', {'id': studentA, 'name': 's'});
        fake.seedEntity('groups', {'id': groupA, 'name': 'g'});
        final r = await h.one(
          cmd('attendance.mark', {
            'studentId': studentA,
            'groupId': groupA,
            'date': '2026-07-03',
            'status': 'present',
          }, clientTs: '2026-07-02T00:30:00+03:00'),
        );
        expect(
          r.status,
          CommandStatus.applied,
          reason: 'local today is 2026-07-02 (UTC+3)',
        );
      },
    );
  });

  test('MemoryRefreshTokenStore round-trips', () async {
    final s = MemoryRefreshTokenStore();
    await s.write('r');
    expect(await s.read(), 'r');
    await s.delete();
    expect(await s.read(), isNull);
    expect(http.Client, isNotNull);
  });
}
