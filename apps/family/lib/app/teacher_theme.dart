import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

/// The theme inside one teacher's screens: only `colorScheme.secondary` and
/// `MdColors.accent`/`onAccent` follow the teacher's branding. Green stays the
/// primary and the scaffold and surfaces never change. A null or unknown accent
/// is the brand green.
ThemeData teacherTheme(Brightness brightness, TeacherBrand brand) {
  final accent = accentFromBranding(brand.branding.accentColor);
  return brightness == Brightness.dark
      ? MdTheme.dark(accent: accent)
      : MdTheme.light(accent: accent);
}

/// The teacher's colour in the family app, whatever theme is around.
MdAccent teacherAccent(TeacherBrand brand) =>
    accentFromBranding(brand.branding.accentColor) ?? MdAccent.green;

/// The teacher's logo when set, otherwise the first letter of the display name
/// on their colour.
class TeacherAvatar extends StatelessWidget {
  const TeacherAvatar(this.brand, {super.key, this.size = 40});

  final TeacherBrand brand;
  final double size;

  @override
  Widget build(BuildContext context) {
    final hue = teacherAccent(brand);
    final logo = brand.branding.logoUrl;
    final monogram = Center(
      child: Text(
        MdAvatar.initial(brand.displayName),
        textScaler: TextScaler.noScaling,
        style: MdType.titleL.copyWith(
          color: hue.on,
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
          decoration: BoxDecoration(shape: BoxShape.circle, color: hue.color),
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
    );
  }
}
