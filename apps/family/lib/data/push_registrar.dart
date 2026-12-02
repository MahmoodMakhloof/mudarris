import 'keyring_store.dart';

/// Registers a key's FCM token with the API after a successful redeem.
/// Task 15 supplies the real one; [NoopPushRegistrar] is the default until then.
abstract class PushRegistrar {
  Future<void> register(KeyEntry entry);
}

class NoopPushRegistrar implements PushRegistrar {
  const NoopPushRegistrar();
  @override
  Future<void> register(KeyEntry entry) async {}
}
