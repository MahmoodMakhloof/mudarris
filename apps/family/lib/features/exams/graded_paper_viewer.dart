import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../core/labels.dart';
import '../../core/paper_image_loader.dart';

/// The student's graded answer photos, one below the other, each with
/// pinch-zoom ([InteractiveViewer]). Ported from the older parent and student
/// exam apps' graded paper views, minus their hard-coded branding.
///
/// A photo URL is signed and short-lived. On a storage `403` the photo calls
/// [onForbidden] (which refetches the exam detail once and returns the fresh
/// URLs) and retries once with the URL it gets back. A second failure shows a
/// retry button, whose tap first calls [onRetry].
class GradedPaperViewer extends StatelessWidget {
  const GradedPaperViewer({
    super.key,
    required this.urls,
    required this.loader,
    required this.onForbidden,
    required this.onRetry,
  });

  final List<String> urls;
  final PaperImageLoader loader;
  final Future<List<String>> Function() onForbidden;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (var i = 0; i < urls.length; i++)
        Padding(
          padding: const EdgeInsetsDirectional.only(bottom: MdSpace.s3),
          child: _PaperPhoto(
            key: ValueKey('paper-$i'),
            index: i,
            count: urls.length,
            url: urls[i],
            loader: loader,
            onForbidden: onForbidden,
            onRetry: onRetry,
          ),
        ),
    ],
  );
}

class _PaperPhoto extends StatefulWidget {
  const _PaperPhoto({
    super.key,
    required this.index,
    required this.count,
    required this.url,
    required this.loader,
    required this.onForbidden,
    required this.onRetry,
  });

  final int index;
  final int count;
  final String url;
  final PaperImageLoader loader;
  final Future<List<String>> Function() onForbidden;
  final VoidCallback onRetry;

  @override
  State<_PaperPhoto> createState() => _PaperPhotoState();
}

enum _Phase { loading, shown, failed }

class _PaperPhotoState extends State<_PaperPhoto> {
  _Phase _phase = _Phase.loading;
  Uint8List? _bytes;
  late String _url = widget.url;

  @override
  void initState() {
    super.initState();
    _load(manual: false);
  }

  @override
  void didUpdateWidget(_PaperPhoto old) {
    super.didUpdateWidget(old);
    // Fresh signed URLs after a refresh: a later retry uses them.
    if (old.url != widget.url) _url = widget.url;
  }

  Future<void> _load({required bool manual}) async {
    if (manual) {
      widget.onRetry();
      setState(() => _phase = _Phase.loading);
    }
    try {
      await _try();
    } on PaperImageForbidden {
      // The signature expired: refetch the exam once, retry once.
      try {
        final fresh = await widget.onForbidden();
        if (widget.index < fresh.length) _url = fresh[widget.index];
        await _try();
      } on Object {
        _fail();
      }
    } on Object {
      _fail();
    }
  }

  Future<void> _try() async {
    final b = await widget.loader.load(_url);
    if (!mounted) return;
    setState(() {
      _bytes = b;
      _phase = _Phase.shown;
    });
  }

  void _fail() {
    if (mounted) setState(() => _phase = _Phase.failed);
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    switch (_phase) {
      case _Phase.loading:
        return const SizedBox(
          height: 160,
          child: Center(child: CircularProgressIndicator()),
        );
      case _Phase.failed:
        return MdCard(
          child: Column(
            children: [
              Text(
                examPaperImageFailed,
                style: MdType.body.copyWith(color: c.textMuted),
              ),
              const SizedBox(height: MdSpace.s2),
              MdButton(
                label: examPaperRetry,
                onPressed: () => _load(manual: true),
              ),
            ],
          ),
        );
      case _Phase.shown:
        return ClipRRect(
          borderRadius: BorderRadius.circular(MdRadius.md),
          child: InteractiveViewer(
            key: Key('paper-image-${widget.index}'),
            minScale: 1,
            maxScale: 5,
            child: Image.memory(
              _bytes!,
              semanticLabel: examPaperPage(widget.index + 1, widget.count),
              fit: BoxFit.contain,
              width: double.infinity,
              errorBuilder: (_, _, _) => const SizedBox(
                height: 160,
                child: Center(child: Text(examPaperImageFailed)),
              ),
            ),
          ),
        );
    }
  }
}
