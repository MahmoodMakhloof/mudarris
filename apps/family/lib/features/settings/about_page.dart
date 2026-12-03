import 'package:flutter/material.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../core/labels.dart';

/// `/settings/about`: name, version (package_info_plus), privacy note and the
/// lost-phone help.
class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text(aboutTitle)),
      body: ListView(
        padding: const EdgeInsetsDirectional.all(MdSpace.s6),
        children: [
          const Center(child: MdShaddaMark(size: 72)),
          const SizedBox(height: MdSpace.s4),
          Text(
            aboutName,
            textAlign: TextAlign.center,
            style: MdType.titleL.copyWith(color: c.text),
          ),
          const SizedBox(height: MdSpace.s2),
          FutureBuilder<PackageInfo>(
            future: PackageInfo.fromPlatform(),
            builder: (context, snap) {
              final v = snap.data?.version;
              return Text(
                v == null ? '' : '$aboutVersionLabel $v',
                key: const Key('about-version'),
                textAlign: TextAlign.center,
                style: MdType.bodyS.copyWith(color: c.textMuted),
              );
            },
          ),
          const SizedBox(height: MdSpace.s6),
          MdCard(
            child: Text(
              aboutPrivacy,
              style: MdType.body.copyWith(color: c.text),
            ),
          ),
          const SizedBox(height: MdSpace.s3),
          MdCard(
            child: Text(
              lostPhoneHelp,
              style: MdType.body.copyWith(color: c.text),
            ),
          ),
        ],
      ),
    );
  }
}
