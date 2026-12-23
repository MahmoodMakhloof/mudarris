import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

/// The theme inside one teacher's screens: only `colorScheme.secondary` and
/// `MdColors.accent`/`onAccent` follow the teacher's branding. Gold stays the
/// primary and the scaffold and surfaces never change. A null or unknown accent
/// is Phase 0's default (gold).
ThemeData teacherTheme(Brightness brightness, TeacherBrand brand) {
  final accent = accentFromBranding(brand.branding.accentColor);
  return brightness == Brightness.dark
      ? MdTheme.dark(accent: accent)
      : MdTheme.light(accent: accent);
}

/// The teacher's logo when set, otherwise a monogram: the first letter of the
/// display name in El Messiri on onyx with a gold ring.
class TeacherAvatar extends StatelessWidget {
  const TeacherAvatar(this.brand, {super.key, this.size = 40});

  final TeacherBrand brand;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final logo = brand.branding.logoUrl;
    final name = brand.displayName.trim();
    final letter = name.isEmpty ? '' : String.fromCharCode(name.runes.first);
    final monogram = Center(
      child: Text(
        letter,
        style: MdType.displayL.copyWith(
          color: c.primary,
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
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: mdLight.surfaceInverse, // onyx in both brightnesses
            border: Border.all(color: c.primary, width: 1.5),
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
    );
  }
}
