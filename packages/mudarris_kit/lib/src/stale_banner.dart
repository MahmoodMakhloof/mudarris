import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mudarris_design/mudarris_design.dart';

/// A slim notice that the data on screen may be old: `آخر تحديث: <age>`
/// (see [StaleBanner.ageText]), and under it the last sync [error] if there is one.
///
/// The age is recomputed every minute. With neither [fetchedAt] nor [error]
/// it renders nothing. [clock] is for tests.
class StaleBanner extends StatefulWidget {
  const StaleBanner(this.fetchedAt, {super.key, this.error, this.clock});

  final DateTime? fetchedAt;
  final String? error;
  final DateTime Function()? clock;

  /// The age line for [fetchedAt] at [now] (a future time reads as now).
  static String ageLabel(DateTime fetchedAt, DateTime now) =>
      'آخر تحديث: ${ageText(now.difference(fetchedAt).inMinutes)}';

  /// How long ago, in Arabic with number agreement and Western digits:
  /// under a minute «الآن»; then minutes, from 60 hours, from 24 h days.
  static String ageText(int minutes) {
    if (minutes < 1) return 'الآن';
    if (minutes < 60) {
      return _ago(minutes, 'دقيقة', 'دقيقتين', 'دقائق', 'دقيقة');
    }
    final hours = minutes ~/ 60;
    if (hours < 24) return _ago(hours, 'ساعة', 'ساعتين', 'ساعات', 'ساعة');
    return _ago(hours ~/ 24, 'يوم', 'يومين', 'أيام', 'يومًا');
  }

  /// 1 singular, 2 dual, 3-10 plural, 11+ singular accusative/genitive.
  static String _ago(int n, String one, String two, String few, String many) =>
      switch (n) {
        1 => 'منذ $one',
        2 => 'منذ $two',
        <= 10 => 'منذ $n $few',
        _ => 'منذ $n $many',
      };

  @override
  State<StaleBanner> createState() => _StaleBannerState();
}

class _StaleBannerState extends State<StaleBanner> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted && widget.fetchedAt != null) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fetchedAt = widget.fetchedAt;
    final error = widget.error;
    if (fetchedAt == null && error == null) return const SizedBox.shrink();

    final c = MdColors.of(context);
    final hasError = error != null;
    final ink = hasError ? c.warn : c.textMuted;
    final now = (widget.clock ?? DateTime.now)();

    return DecoratedBox(
      decoration: BoxDecoration(
        color: hasError ? c.warnSoft : c.surfaceRaised,
        borderRadius: BorderRadius.circular(MdRadius.md),
        border: hasError ? null : Border.all(color: c.hairline),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.symmetric(
          horizontal: MdSpace.s3,
          vertical: MdSpace.s2,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.only(top: 2),
              child: Icon(
                hasError ? Icons.cloud_off_outlined : Icons.schedule,
                size: 18,
                color: ink,
              ),
            ),
            const SizedBox(width: MdSpace.s2),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (fetchedAt != null)
                    Text(
                      StaleBanner.ageLabel(fetchedAt, now),
                      style: MdType.bodyS.copyWith(color: c.textMuted),
                    ),
                  if (error != null)
                    Text(error, style: MdType.bodyS.copyWith(color: c.warn)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
