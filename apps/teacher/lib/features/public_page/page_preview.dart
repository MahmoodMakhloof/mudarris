import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../core/teacher_copy.dart';

/// `مدرس فيزياء وكيمياء`; empty when he named no subject.
String teacherOfAr(TeacherProfileRow p) => p.subjects.isEmpty
    ? ''
    : '${p.gender == Gender.female ? 'مدرسة' : 'مدرس'} ${p.subjects.join(' و')}';

MdAccent pageAccent(TeacherProfileRow p) =>
    accentFromBranding(p.accent) ?? MdAccent.green;

/// The top of his page as a family sees it on the phone: the cover or his colour, his logo over its edge, his name and the
/// line under it.
class PagePreview extends StatelessWidget {
  const PagePreview({super.key, required this.profile, this.logo, this.cover});

  final TeacherProfileRow profile;
  final Uint8List? logo;
  final Uint8List? cover;

  static const _logoSide = 84.0;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context).paper;
    final accent = pageAccent(profile);
    final of = teacherOfAr(profile);
    final slogan = (profile.slogan ?? '').trim();
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(MdRadius.paper),
        border: Border.all(color: c.hairline),
      ),
      child: Column(
        children: [
          Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.bottomCenter,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: _logoSide / 2),
                child: AnimatedContainer(
                  duration: mdDuration(context, MdMotion.base),
                  width: double.infinity,
                  height: cover == null ? 84 : null,
                  color: accent.color,
                  child: cover == null
                      ? null
                      : AspectRatio(
                          aspectRatio: 3,
                          child: Image.memory(cover!, fit: BoxFit.cover),
                        ),
                ),
              ),
              Container(
                width: _logoSide,
                height: _logoSide,
                clipBehavior: Clip.antiAlias,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: c.surface,
                  borderRadius: BorderRadius.circular(25),
                  border: Border.all(
                    color: c.surface,
                    width: 4,
                    strokeAlign: BorderSide.strokeAlignOutside,
                  ),
                ),
                child: logo == null
                    ? Container(
                        color: accent.color.withValues(alpha: 0.16),
                        alignment: Alignment.center,
                        child: Text(
                          profile.displayName.trim().characters.firstOrNull ??
                              '',
                          style: MdType.displayL.copyWith(color: c.text),
                        ),
                      )
                    : Image.memory(
                        logo!,
                        width: _logoSide,
                        height: _logoSide,
                        fit: BoxFit.cover,
                      ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 18),
            child: Column(
              children: [
                if (of.isNotEmpty)
                  Text(
                    of,
                    textAlign: TextAlign.center,
                    style: MdType.bodyS.copyWith(color: c.textMuted),
                  ),
                Text(
                  TeacherCopy(profile).titleWithName,
                  textAlign: TextAlign.center,
                  style: MdType.displayL.copyWith(color: c.text),
                ),
                if (slogan.isNotEmpty)
                  Text(
                    slogan,
                    textAlign: TextAlign.center,
                    style: MdType.body.copyWith(color: c.textMuted),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
