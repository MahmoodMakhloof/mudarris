import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/di.dart';
import '../../data/recovery_notice.dart';
import '../../l10n/gen/app_localizations.dart';
import '../switcher/child_switcher.dart';

/// First screen when no key is stored.
class WelcomePage extends StatelessWidget {
  const WelcomePage({super.key});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final c = MdColors.of(context);
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsetsDirectional.all(MdSpace.s6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (getIt.isRegistered<RecoveryNotice>())
                RecoveryNoticeBanner(
                  visible: getIt<RecoveryNotice>().visible,
                  onDismiss: getIt<RecoveryNotice>().dismiss,
                ),
              const Spacer(),
              const Center(child: MdLogo(height: 64, animate: true)),
              const SizedBox(height: MdSpace.s6),
              Text(
                l.welcomeTitle,
                textAlign: TextAlign.center,
                style: MdType.titleL.copyWith(color: c.text),
              ),
              const SizedBox(height: MdSpace.s3),
              Text(
                l.welcomeBody,
                textAlign: TextAlign.center,
                style: MdType.body.copyWith(color: c.textMuted),
              ),
              const Spacer(),
              MdButton(
                label: l.welcomeAddCode,
                expand: true,
                onPressed: () => context.push('/add-code'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
