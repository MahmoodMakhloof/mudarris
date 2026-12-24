import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/teacher_copy.dart';

/// The card as it comes out of the printer, for the page that prints it: the teacher on top, the student and the card's code.
/// Always on white paper. The family's codes are secrets, so their squares are only drawn as places.
class CardPreview extends StatelessWidget {
  const CardPreview({
    super.key,
    required this.student,
    required this.copy,
    required this.withFamily,
    this.accent = MdAccent.green,
    this.logo,
    this.groupName,
    this.subject,
  });

  final StudentRow student;
  final TeacherCopy copy;

  /// The teacher's own colour and picture.
  final MdAccent accent;
  final Uint8List? logo;
  final String? groupName;
  final String? subject;

  /// The parent's and the student's codes are printed too.
  final bool withFamily;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'شكل البطاقة',
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 300),
        // The size of the real one, in points of a tenth of a millimetre.
        child: AspectRatio(
          aspectRatio: 85 / 54,
          child: FittedBox(
            child: MediaQuery.withNoTextScaling(
              child: Container(
                width: 340,
                height: 216,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: MdPalette.paper,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: MdPalette.line),
                ),
                child: Column(
                  children: [
                    Container(
                      width: double.infinity,
                      height: 46,
                      color: accent.color,
                      alignment: Alignment.center,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                copy.titleWithName,
                                maxLines: 1,
                                style: MdType.bodyStrong.copyWith(
                                  color: accent.on,
                                  height: 1.2,
                                ),
                              ),
                              if ((subject ?? '').isNotEmpty)
                                Text(
                                  subject!,
                                  maxLines: 1,
                                  style: MdType.caption.copyWith(
                                    color: accent.on,
                                    height: 1.2,
                                  ),
                                ),
                            ],
                          ),
                          if (logo case final bytes?)
                            PositionedDirectional(
                              start: 12,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(7),
                                child: Image.memory(
                                  bytes,
                                  width: 34,
                                  height: 34,
                                  fit: BoxFit.cover,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      student.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MdType.titleM.copyWith(
                        color: MdPalette.ink,
                        height: 1.2,
                      ),
                    ),
                    if ((groupName ?? '').isNotEmpty)
                      Text(
                        groupName!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MdType.caption.copyWith(color: MdPalette.muted),
                      ),
                    const Spacer(),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _Code(
                          caption: student.cardCode,
                          child: QrImageView(
                            data: student.cardCode,
                            size: 74,
                            padding: EdgeInsets.zero,
                            eyeStyle: const QrEyeStyle(
                              eyeShape: QrEyeShape.square,
                              color: MdPalette.ink,
                            ),
                            dataModuleStyle: const QrDataModuleStyle(
                              dataModuleShape: QrDataModuleShape.square,
                              color: MdPalette.ink,
                            ),
                          ),
                        ),
                        if (withFamily) ...[
                          const _Code(caption: 'ولي الأمر', child: _Hidden()),
                          const _Code(caption: 'الطالب', child: _Hidden()),
                        ],
                      ],
                    ),
                    const SizedBox(height: 10),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _Code extends StatelessWidget {
  const _Code({required this.caption, required this.child});

  final String caption;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      child,
      const SizedBox(height: 3),
      Text(
        caption,
        style: MdType.caption.copyWith(color: MdPalette.muted, height: 1.2),
      ),
    ],
  );
}

/// The place of a family code.
class _Hidden extends StatelessWidget {
  const _Hidden();

  @override
  Widget build(BuildContext context) => Container(
    width: 74,
    height: 74,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: MdPalette.line,
      borderRadius: BorderRadius.circular(6),
    ),
    child: const Icon(
      Icons.qr_code_2_rounded,
      size: 40,
      color: MdPalette.muted,
    ),
  );
}
