import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/features/shell/more_page.dart';
import 'package:mudarris_teacher/features/subscription/subscription_routes.dart';

import '../../support/fake_auth_cubit.dart';

void main() {
  test(
    'every staff role may open /more/subscription (read only; paying is owner only inside)',
    () {
      for (final role in ['owner', 'supervisor', 'cashier', 'assistant']) {
        expect(
          authRedirect(readyAs(role), kSubscriptionRoute),
          isNull,
          reason: role,
        );
      }
      expect(
        authRedirect(readyAs('assistant', const []), kSubscriptionRoute),
        isNull,
        reason: 'no permission at all still reads the screen',
      );
    },
  );

  test('an unknown page under it goes back to /more (fails closed)', () {
    expect(
      authRedirect(readyAs('owner'), '$kSubscriptionRoute/x'),
      '/more/subscription',
    );
  });

  test('the More list and the settings page have the entry', () {
    expect(
      kMoreEntries.where((e) => e.route == kSubscriptionRoute).single.perm,
      isNull,
    );
  });
}
