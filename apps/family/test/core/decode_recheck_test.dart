import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_family/core/decode_recheck.dart';
import 'package:mudarris_family/data/etag_cache.dart';
import 'package:mudarris_family/data/family_read_repository.dart';

class _Reads extends Fake implements FamilyReadRepository {
  final refreshed = <String>[];
  @override
  Future<void> refresh(
    String entryId,
    String path, {
    Map<String, String>? query,
    bool force = false,
  }) async => refreshed.add(cacheKey(path, query));
}

const _decodeFail = Cached<Object>(
  error: FamilyReadError(FamilyReadErrorKind.decode),
);

const _forbidden = Cached<Object>(
  error: FamilyReadError(
    FamilyReadErrorKind.forbidden,
    status: 403,
    code: 'forbidden_scope',
  ),
);

void main() {
  test('P4-403: a 403 arms the recheck once, even beside cached data', () {
    final r = DecodeRecheck(
      reads: _Reads(),
      entryId: 'e',
      recheck: (_) async => false,
    );
    expect(r.arm(_forbidden), isTrue);
    expect(r.rechecking, isTrue);
    expect(r.arm(_forbidden), isFalse, reason: 'bounded to one attempt');
    const stale = Cached<Object>(
      data: 1,
      error: FamilyReadError(FamilyReadErrorKind.forbidden, status: 403),
    );
    expect(r.arm(stale), isFalse, reason: 'same failure, still one attempt');
    expect(r.arm(const Cached<Object>(data: 1)), isFalse);
    expect(r.arm(_forbidden), isTrue, reason: 'a healthy body re-arms it');
  });

  test('other forbidden-looking and non-403 errors never arm it', () {
    final r = DecodeRecheck(
      reads: _Reads(),
      entryId: 'e',
      recheck: (_) async => false,
    );
    const server = Cached<Object>(
      error: FamilyReadError(FamilyReadErrorKind.server, status: 500),
    );
    const rate = Cached<Object>(
      error: FamilyReadError(FamilyReadErrorKind.rateLimited, status: 429),
    );
    expect(r.arm(server), isFalse);
    expect(r.arm(rate), isFalse);
    expect(r.rechecking, isFalse);
  });

  test('arm sets rechecking before anything is emitted, and only once', () {
    final r = DecodeRecheck(
      reads: _Reads(),
      entryId: 'e',
      recheck: (_) async => false,
    );
    expect(r.arm(_decodeFail), isTrue);
    expect(r.rechecking, isTrue);
    expect(r.arm(_decodeFail), isFalse);
    // Data re-arms it.
    expect(r.arm(const Cached<Object>(data: 1)), isFalse);
    expect(r.arm(_decodeFail), isTrue);
  });

  test(
    'a recheck that throws is settled as unchanged, never unhandled',
    () async {
      final reads = _Reads();
      final r = DecodeRecheck(
        reads: reads,
        entryId: 'e',
        recheck: (_) async => throw StateError('boom'),
      );
      r.arm(_decodeFail);
      var settled = 0;
      await r.run('/p', () => settled++);
      expect(settled, 1);
      expect(r.rechecking, isFalse);
      expect(reads.refreshed, isEmpty);
    },
  );

  test('a scope change refetches the path with force', () async {
    final reads = _Reads();
    final r = DecodeRecheck(
      reads: reads,
      entryId: 'e',
      recheck: (_) async => true,
    );
    r.arm(_decodeFail);
    var settled = 0;
    await r.run('/p', () => settled++, query: {'month': '2026-12'});
    expect(settled, 0);
    expect(reads.refreshed, ['/p?month=2026-12']);
  });
}
