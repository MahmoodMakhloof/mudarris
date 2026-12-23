import 'package:flutter/material.dart';

import '../md_colors.dart';
import '../motion.dart';
import '../tokens.g.dart';

/// A person: the first letter of [name] on a tint of their group's [color].
class MdAvatar extends StatelessWidget {
  const MdAvatar({
    super.key,
    required this.name,
    this.color,
    this.size = 40,
    this.solid = false,
  });

  final String name;
  final Color? color;
  final double size;

  /// White circle with the letter in [color], for a coloured header.
  final bool solid;

  /// The first letter of the first name, without a title such as «أ/» or «د.».
  static String initial(String name) {
    final words = name.trim().split(RegExp(r'[\s/.]+'))
      ..removeWhere((w) => w.isEmpty);
    if (words.isEmpty) return '؟';
    final word = words.length > 1 && words.first.characters.length == 1
        ? words[1]
        : words.first;
    return word.characters.first;
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final hue = color ?? c.primary;
    return ExcludeSemantics(
      child: AnimatedContainer(
        duration: mdDuration(context, const Duration(milliseconds: 450)),
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: solid ? const Color(0xFFFFFFFF) : c.tint(hue),
          shape: BoxShape.circle,
        ),
        child: Text(
          initial(name),
          textScaler: TextScaler.noScaling,
          style: MdType.titleM.copyWith(
            fontSize: size * 0.42,
            height: 1,
            color: solid ? hue : c.ink(hue),
          ),
        ),
      ),
    );
  }
}

/// The solid tile behind an icon that names a section, as on the website.
class MdIconTile extends StatelessWidget {
  const MdIconTile(
    this.icon, {
    super.key,
    this.section = MdSection.info,
    this.color,
    this.size = 44,
    this.quiet = false,
  });

  final IconData icon;
  final MdSection section;

  /// A group or teacher colour instead of a [section]'s.
  final Color? color;
  final double size;

  /// Grey: read, or done with.
  final bool quiet;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context).paper;
    final (fill, ink) = quiet
        ? (c.surfaceSunken, c.textMuted)
        : color == null
        ? c.solid(section)
        : (color!, const Color(0xFFFFFFFF));
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(size * 0.31),
      ),
      child: Icon(icon, size: size * 0.5, color: ink),
    );
  }
}

/// A solid tile in a group's colour with a short text: its grade or its time.
class MdColorTile extends StatelessWidget {
  const MdColorTile(
    this.label, {
    super.key,
    required this.color,
    this.on = const Color(0xFFFFFFFF),
    this.width = 52,
    this.height = 46,
  });

  final String label;
  final Color color;
  final Color on;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: mdDuration(context, const Duration(milliseconds: 450)),
    width: width,
    height: height,
    alignment: Alignment.center,
    padding: const EdgeInsets.symmetric(horizontal: 4),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(MdRadius.lg),
    ),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        label,
        maxLines: 1,
        style: MdType.bodyStrong.copyWith(
          color: on,
          fontWeight: FontWeight.w800,
        ),
      ),
    ),
  );
}

/// A day on a solid tile of a section's colour: the day of the month in figures over the month's name.
class MdDateTile extends StatelessWidget {
  const MdDateTile({
    super.key,
    required this.day,
    required this.month,
    this.section = MdSection.info,
    this.size = 52,
  });

  final String day;
  final String month;
  final MdSection section;
  final double size;

  @override
  Widget build(BuildContext context) {
    final (fill, on) = MdColors.of(context).paper.solid(section);
    Widget line(String text, double size, double height) => FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        text,
        maxLines: 1,
        textScaler: TextScaler.noScaling,
        style: MdType.titleL.copyWith(
          color: on,
          fontSize: size,
          height: height,
        ),
      ),
    );
    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.symmetric(horizontal: 3),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(size * 0.29),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [line(day, size * 0.44, 1.1), line(month, size * 0.21, 1.4)],
      ),
    );
  }
}
