import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

/// The theme inside one teacher's screens: only `colorScheme.secondary` and
/// `MdColors.accent`/`onAccent` follow the teacher's branding. Green stays the
/// primary and the scaffold and surfaces never change. A null or unknown accent
/// is the brand green, the same solid one in the dark theme.
ThemeData teacherTheme(Brightness brightness, TeacherBrand brand) {
  final accent = teacherAccent(brand);
  return brightness == Brightness.dark
      ? MdTheme.dark(accent: accent)
      : MdTheme.light(accent: accent);
}

/// The teacher's colour in the family app, whatever theme is around.
MdAccent teacherAccent(TeacherBrand brand) =>
    accentFromBranding(brand.branding.accentColor) ?? MdAccent.green;

/// The band at the top of a teacher's screen, in their colour (the theme's accent). A tab's band carries on from the
/// shell's header without a seam; [overlap] is a white card that hangs off its lower edge.
class TeacherBand extends StatelessWidget {
  const TeacherBand({
    super.key,
    this.padding = const EdgeInsetsDirectional.fromSTEB(16, 6, 16, 20),
    this.child,
    this.overlap,
  });

  final EdgeInsetsDirectional padding;
  final Widget? child;
  final Widget? overlap;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context).paper;
    return MdBand(
      color: c.accent,
      on: c.onAccent,
      padding: padding,
      overlap: overlap,
      child: child,
    );
  }
}

/// The teacher's logo when set, otherwise the first letter of the display name
/// on their colour.
class TeacherAvatar extends StatelessWidget {
  const TeacherAvatar(
    this.brand, {
    super.key,
    this.size = 40,
    this.onBand = false,
  });

  final TeacherBrand brand;
  final double size;

  /// On a band in the teacher's own colour: a white circle with the letter in that colour, or the logo in a white ring.
  final bool onBand;

  @override
  Widget build(BuildContext context) {
    final hue = teacherAccent(brand);
    final (fill, ink) = onBand ? (hue.on, hue.color) : (hue.color, hue.on);
    final logo = brand.branding.logoUrl;
    final monogram = Center(
      child: Text(
        MdAvatar.initial(brand.displayName),
        textScaler: TextScaler.noScaling,
        style: MdType.titleL.copyWith(
          color: ink,
          fontSize: size * 0.45,
          height: 1,
        ),
      ),
    );
    return Semantics(
      label: brand.displayName,
      image: true,
      child: SizedBox.square(
        dimension: size,
        child: DecoratedBox(
          decoration: BoxDecoration(shape: BoxShape.circle, color: fill),
          child: Padding(
            padding: EdgeInsets.all(
              onBand && logo != null && logo.isNotEmpty ? 2 : 0,
            ),
            child: ClipOval(
              child: logo == null || logo.isEmpty
                  ? monogram
                  : Image.network(
                      logo,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => monogram,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
