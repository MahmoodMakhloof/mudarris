import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/session/session_store.dart';

import '../../support/memory_kv.dart';

void main() {
  late MemoryKv kv;
  late SessionStore store;

  const user = StaffUser(id: 'u1', email: 'a@b.test', displayName: 'أحمد');
  const tenant = TenantRef(id: 't1', displayName: 'سنتر');

  setUp(() {
    kv = MemoryKv();
    store = SessionStore(kv);
  });

  test('every key lives under the session_ prefix', () async {
    await store.write('ref-1');
    await store.saveIdentity(user, tenant);
    await store.setPushToken('push-1');
    await store.setMustChangePassword(true);
    await store.saveClaims(
      const Claims(userId: 'u1', tenantId: 't1', role: 'owner', perms: []),
    );
    expect(kv.values.keys, everyElement(startsWith('session_')));
    expect(kv.values.length, 6);
  });

  test('refresh token round-trips as a RefreshTokenStore', () async {
    final RefreshTokenStore r = store;
    expect(await r.read(), isNull);
    await r.write('ref-1');
    expect(await r.read(), 'ref-1');
    await r.delete();
    expect(await r.read(), isNull);
  });

  test('user and tenant round-trip', () async {
    await store.saveIdentity(user, tenant);
    final u = await store.user();
    final t = await store.tenant();
    expect(u!.id, 'u1');
    expect(u.displayName, 'أحمد');
    expect(u.email, 'a@b.test');
    expect(t!.id, 't1');
    expect(t.displayName, 'سنتر');
  });

  test('claims round-trip', () async {
    await store.saveClaims(
      const Claims(
        userId: 'u1',
        tenantId: 't1',
        role: 'cashier',
        perms: ['view_students'],
      ),
    );
    final c = await store.claims();
    expect(c!.role, 'cashier');
    expect(c.perms, ['view_students']);
  });

  test('a corrupt stored value reads as missing', () async {
    kv.values['session_user'] = '{not json';
    expect(await store.user(), isNull);
  });

  test('clearSession drops everything but the device push token', () async {
    await store.write('ref-1');
    await store.saveIdentity(user, tenant);
    await store.setPushToken('push-1');
    await store.setMustChangePassword(true);
    await store.clearSession();
    expect(await store.read(), isNull);
    expect(await store.user(), isNull);
    expect(await store.tenant(), isNull);
    expect(await store.mustChangePassword(), isFalse);
    expect(await store.pushToken(), 'push-1');
  });
}
