import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/di.dart';
import '../../core/labels.dart';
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
    final (green, on) = c.solid(MdSection.home);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
      ),
      child: Scaffold(
        backgroundColor: c.surface,
        body: LayoutBuilder(
          builder: (context, box) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: box.maxHeight),
              child: IntrinsicHeight(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: ColoredBox(
                        color: green,
                        child: SafeArea(
                          bottom: false,
                          child: Padding(
                            padding: const EdgeInsetsDirectional.fromSTEB(
                              MdSpace.s5,
                              MdSpace.s2,
                              MdSpace.s5,
                              MdSpace.s6,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (getIt.isRegistered<RecoveryNotice>())
                                  RecoveryNoticeBanner(
                                    visible: getIt<RecoveryNotice>().visible,
                                    onDismiss: getIt<RecoveryNotice>().dismiss,
                                  ),
                                const Spacer(),
                                const SizedBox(height: MdSpace.s6),
                                const Align(
                                  alignment: AlignmentDirectional.centerStart,
                                  child: MdLogo(
                                    height: 56,
                                    onDark: true,
                                    animate: true,
                                  ),
                                ),
                                const SizedBox(height: MdSpace.s5),
                                Text(
                                  l.welcomeTitle,
                                  style: MdType.displayL.copyWith(
                                    color: on,
                                    height: 1.25,
                                  ),
                                ),
                                const SizedBox(height: MdSpace.s1),
                                Text(
                                  l.welcomeBody,
                                  style: MdType.bodyL.copyWith(color: on),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    const _Inside(),
                    SafeArea(
                      top: false,
                      child: Padding(
                        padding: const EdgeInsetsDirectional.all(MdSpace.s5),
                        child: MdButton(
                          label: l.welcomeAddCode,
                          expand: true,
                          onPressed: () => context.push('/add-code'),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What a code opens, as blocks in the colours those parts keep inside the app.
class _Inside extends StatelessWidget {
  const _Inside();

  static const _parts = [
    (MdSection.attendance, Icons.fact_check_outlined, tabAttendance),
    (MdSection.homework, Icons.assignment_outlined, tabHomework),
    (MdSection.money, Icons.account_balance_wallet_outlined, tabAccounts),
    (MdSection.exam, Icons.quiz_outlined, tabExams),
  ];

  @override
  Widget build(BuildContext context) => IntrinsicHeight(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, (section, icon, label)) in _parts.indexed)
          Expanded(
            child: MdUnroll(
              delay: Duration(milliseconds: 90 * i),
              child: Container(
                color: section.color,
                padding: const EdgeInsetsDirectional.fromSTEB(4, 14, 4, 12),
                child: Column(
                  children: [
                    Icon(icon, color: section.on, size: 26),
                    const SizedBox(height: 4),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        label,
                        maxLines: 1,
                        style: MdType.bodyS.copyWith(
                          color: section.on,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    ),
  );
}
