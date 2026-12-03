import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../core/labels.dart';
import '../../data/expired_keys.dart';

/// One banner per code the server rejected with `401`: which child, the plan's
/// text, a way to scan the card again and a way to dismiss it.
class ExpiredKeyBanner extends StatelessWidget {
  const ExpiredKeyBanner({super.key, required this.notices});
  final ExpiredKeyNotices notices;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: notices,
    builder: (context, _) {
      final items = notices.items;
      if (items.isEmpty) return const SizedBox.shrink();
      final c = MdColors.of(context);
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final k in items)
            Padding(
              key: Key('expired-${k.entryId}'),
              padding: const EdgeInsetsDirectional.fromSTEB(
                MdSpace.s4,
                MdSpace.s2,
                MdSpace.s4,
                0,
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: c.warnSoft,
                  borderRadius: BorderRadius.circular(MdRadius.md),
                ),
                child: Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(
                    MdSpace.s3,
                    MdSpace.s2,
                    MdSpace.s1,
                    MdSpace.s2,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsetsDirectional.only(
                          top: MdSpace.s2,
                        ),
                        child: Icon(
                          Icons.info_outline,
                          color: c.warn,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: MdSpace.s2),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsetsDirectional.only(
                                top: MdSpace.s2,
                              ),
                              child: Text(
                                '${k.studentName} · ${k.tenantName}',
                                style: MdType.bodyStrong.copyWith(
                                  color: c.warn,
                                ),
                              ),
                            ),
                            Text(
                              keyExpiredNotice,
                              style: MdType.body.copyWith(color: c.warn),
                            ),
                            Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: TextButton(
                                key: const Key('expired-scan-again'),
                                style: TextButton.styleFrom(
                                  minimumSize: const Size(48, 48),
                                  foregroundColor: c.warn,
                                ),
                                onPressed: () {
                                  notices.dismiss(k.entryId);
                                  context.push('/add-code');
                                },
                                child: const Text(keyExpiredScanAgain),
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        key: const Key('expired-dismiss'),
                        tooltip: dismissLabel,
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        icon: Icon(Icons.close, color: c.warn, size: 20),
                        onPressed: () => notices.dismiss(k.entryId),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}
