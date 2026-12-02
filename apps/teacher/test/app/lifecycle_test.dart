import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/app/lifecycle_host.dart';

import '../support/fake_auth_cubit.dart';
import '../support/fake_sync.dart';

void main() {
  testWidgets('pause and resume reach AuthCubit and the sync layer', (
    tester,
  ) async {
    final auth = FakeAuthCubit(readyAs('owner'));
    final sync = FakeSyncAccess();
    await tester.pumpWidget(
      LifecycleHost(auth: auth, sync: sync, child: const SizedBox()),
    );

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(auth.paused, 0, reason: 'inactive is a transient state');

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(auth.paused, 1);
    expect(sync.paused, 1);
    expect(auth.resumed, 0);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(auth.resumed, 1);
    expect(sync.resumed, 1);
  });

  testWidgets('stops observing when removed', (tester) async {
    final auth = FakeAuthCubit(readyAs('owner'));
    final sync = FakeSyncAccess();
    await tester.pumpWidget(
      LifecycleHost(auth: auth, sync: sync, child: const SizedBox()),
    );
    await tester.pumpWidget(const SizedBox());
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(auth.paused, 0);
  });
}
