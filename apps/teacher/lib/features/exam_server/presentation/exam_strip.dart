import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../../app/permission_gate.dart';
import '../../../core/count_label.dart';
import '../../exams/exam_routes.dart';
import 'exam_server_bloc.dart';

/// The way back to an exam this phone is running, on every page but the exam's own: the room goes on while the teacher
/// looks at something else. A student who starts to wait for him turns it amber and shakes the phone once.
class ExamStrip extends StatelessWidget {
  const ExamStrip({
    super.key,
    required this.cubit,
    required this.onOpen,
    this.hidden = false,
  });

  final ExamServerCubit cubit;
  final void Function(String examId) onOpen;

  /// The exam's own page is open: only the shake is left.
  final bool hidden;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    if (!context.can(kRunExams)) return const SizedBox.shrink();
    return BlocConsumer<ExamServerCubit, ExamServerState>(
      bloc: cubit,
      listenWhen: (before, now) => now.asking > before.asking,
      listener: (_, _) => HapticFeedback.heavyImpact(),
      buildWhen: (before, now) =>
          before.live != now.live ||
          before.examId != now.examId ||
          before.asking != now.asking,
      builder: (context, s) {
        final id = s.examId;
        if (hidden || !s.live || id == null) return const SizedBox.shrink();
        final (fill, on) = s.asking > 0
            ? (c.cautionFill, c.onCautionFill)
            : c.solid(MdSection.exam);
        return Material(
          key: const Key('examStrip'),
          color: fill,
          child: InkWell(
            onTap: () => onOpen(id),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsetsDirectional.symmetric(
                  horizontal: MdSpace.s4,
                  vertical: MdSpace.s2,
                ),
                child: Row(
                  children: [
                    Icon(
                      s.asking > 0
                          ? Icons.front_hand_outlined
                          : Icons.wifi_tethering_rounded,
                      size: 20,
                      color: on,
                    ),
                    const SizedBox(width: MdSpace.s2),
                    Expanded(
                      child: Text(switch (s.asking) {
                        0 => 'الامتحان شغّال',
                        1 => 'طالب مستنيك في الامتحان',
                        final n => '${studentsAr(n)} مستنيينك في الامتحان',
                      }, style: MdType.bodyStrong.copyWith(color: on)),
                    ),
                    Text(
                      'ارجع له',
                      style: MdType.bodyS.copyWith(
                        color: on,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, size: 20, color: on),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
