import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../core/labels.dart';
import '../../data/keyring_store.dart';

/// `امتحان دلوقتي`: the student's way into the LAN exam. A tab body with one
/// button that opens the connect page (`/lan`). Fail closed: only a student
/// key gets it; the shell never offers the tab to a parent.
Widget examNowTab(KeyEntry entry) {
  if (entry.scope != FamilyScope.student) return const SizedBox.shrink();
  return Builder(
    builder: (context) => Center(
      child: Padding(
        padding: const EdgeInsetsDirectional.all(MdSpace.s6),
        child: MdEmptyState(
          icon: Icons.bolt_rounded,
          section: MdSection.exam,
          title: tabExamNow,
          body: examNowHint,
          action: MdButton(
            key: const Key('exam-now-open'),
            label: examNowOpen,
            onPressed: () => context.push('/lan'),
          ),
        ),
      ),
    ),
  );
}
