import 'package:flutter/material.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../data/sync/sync_engine.dart';

/// The app-bar sync indicator: a green dot while sending, a red dot when
/// something needs attention (unacknowledged rejections, quarantined commands, a
/// blocked queue, an app update), and the number of pending commands.
class SyncBadge extends StatelessWidget {
  const SyncBadge({super.key, required this.status, this.onTap});

  final Stream<SyncStatus> status;
  final VoidCallback? onTap;

  /// Whether [s] needs the teacher's attention (brick dot).
  static bool needsAttention(SyncStatus s) =>
      s.rejectedUnacknowledged > 0 ||
      s.quarantined > 0 ||
      s.blockedPermanent ||
      s.updateRequired ||
      s.stuckPhotos > 0;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<SyncStatus>(
      stream: status,
      builder: (context, snap) {
        final s = snap.data;
        final c = MdColors.of(context);
        final attention = s != null && needsAttention(s);
        final dot = s == null
            ? null
            : attention
            ? const Key('sync-dot-brick')
            : s.sending
            ? const Key('sync-dot-sending')
            : null;
        final dotColor = attention ? c.warnFill : c.primaryText;
        return Semantics(
          button: true,
          label: 'حالة المزامنة',
          child: InkResponse(
            onTap: onTap,
            radius: 24,
            child: Padding(
              padding: const EdgeInsetsDirectional.symmetric(
                horizontal: MdSpace.s3,
                vertical: MdSpace.s2,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.sync, size: 25, color: c.textMuted),
                  if (s != null && s.pending > 0) ...[
                    const SizedBox(width: MdSpace.s1),
                    Text(
                      '${s.pending}',
                      style: MdType.label.copyWith(color: c.text),
                    ),
                  ],
                  if (dot != null) ...[
                    const SizedBox(width: MdSpace.s1),
                    DecoratedBox(
                      key: dot,
                      decoration: BoxDecoration(
                        color: dotColor,
                        shape: BoxShape.circle,
                        border: Border.all(color: c.text, width: 1.5),
                      ),
                      child: const SizedBox.square(dimension: 10),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
