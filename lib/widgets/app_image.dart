import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

const doriBaseArtwork = 'assets/dori_00.jpg';

/// Liquipedia thumbnail to the original (1920x1080) file. Other URLs are
/// returned unchanged.
String fullImage(String url) {
  final m = RegExp(
    r'^(https?://liquipedia\.net/commons/images)/thumb/([^/]+/[^/]+)/([^/]+)/\d+px-[^/]+$',
  ).firstMatch(url);
  if (m == null) return url;
  return '${m.group(1)}/${m.group(2)}/${m.group(3)}';
}

/// False for empty, non-http and placeholder-service URLs.
bool isUsableImageUrl(String url) {
  if (!url.startsWith('http')) return false;
  return Uri.tryParse(url)?.host != 'via.placeholder.com';
}

/// Quiet panel behind every image. Shows [label] when the image is missing.
class _Panel extends StatelessWidget {
  final String label;

  const _Panel({this.label = ''});

  @override
  Widget build(BuildContext context) {
    final cs = context.colors;
    return ColoredBox(
      color: cs.surfaceContainerHigh,
      child: label.isEmpty
          ? null
          : Center(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  label.toUpperCase(),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: archivo(13,
                      weight: 800,
                      width: 70,
                      height: 1.1,
                      color: cs.onSurfaceVariant),
                ),
              ),
            ),
    );
  }
}

int _px(double logical, double dpr) =>
    (logical * dpr).round().clamp(1, 4096).toInt();

ImageProvider _provider(String url, int? w, int? h) =>
    ResizeImage.resizeIfNeeded(w, h, CachedNetworkImageProvider(url));

/// Network image that fills its parent. The parent must give a bounded size.
///
/// Loads the full size file first, then the given URL, then a panel with
/// [label]. [sourceAspect] is width over height of the file; it decides
/// whether the decode is limited by width or by height when the box is
/// cover-cropped. [decodeHeight] (logical px) fixes the decode size instead
/// of reading it from the layout, so a shared element keeps one cache entry.
/// [previewHeight] shows that smaller decode (usually already cached) under
/// the sharp one while it loads.
class AppImage extends StatefulWidget {
  final String url;
  final BoxFit fit;
  final Alignment alignment;
  final double sourceAspect;
  final String label;
  final double? decodeHeight;
  final double? previewHeight;
  final bool preferThumbnail;

  const AppImage({
    super.key,
    required this.url,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.sourceAspect = 16 / 9,
    this.label = '',
    this.decodeHeight,
    this.previewHeight,
    this.preferThumbnail = false,
  });

  @override
  State<AppImage> createState() => _AppImageState();
}

class _AppImageState extends State<AppImage> {
  int _stage = 0;

  List<String> get _candidates {
    final full = fullImage(widget.url);
    // Small rows already have a site-sized thumbnail when one is supplied.
    return widget.preferThumbnail
        ? [widget.url, if (full != widget.url) full]
        : [full, if (full != widget.url) widget.url];
  }

  @override
  void didUpdateWidget(AppImage old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) _stage = 0;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.url == doriBaseArtwork) {
      return Image.asset(
        doriBaseArtwork,
        width: double.infinity,
        height: double.infinity,
        fit: widget.fit,
        alignment: widget.alignment,
      );
    }
    final candidates = _candidates;
    if (!isUsableImageUrl(widget.url) || _stage >= candidates.length) {
      return _Panel(label: widget.label);
    }
    final url = candidates[_stage];
    final stage = _stage;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final animate = !MediaQuery.disableAnimationsOf(context);
    final preview = widget.previewHeight;

    return LayoutBuilder(
      builder: (context, c) {
        int? w;
        int? h;
        final fixed = widget.decodeHeight;
        if (fixed != null) {
          h = _px(fixed, dpr);
        } else if (c.hasBoundedWidth &&
            c.hasBoundedHeight &&
            c.maxWidth > 0 &&
            c.maxHeight > 0) {
          final boxAspect = c.maxWidth / c.maxHeight;
          final byHeight =
              widget.fit == BoxFit.cover && boxAspect < widget.sourceAspect;
          if (byHeight) {
            h = _px(c.maxHeight, dpr);
          } else {
            w = _px(c.maxWidth, dpr);
          }
        }
        return SizedBox.expand(
          child: Stack(
            fit: StackFit.expand,
            children: [
              const _Panel(),
              if (preview != null)
                Image(
                  image: _provider(url, null, _px(preview, dpr)),
                  fit: widget.fit,
                  alignment: widget.alignment,
                  filterQuality: FilterQuality.medium,
                  gaplessPlayback: true,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              Image(
                key: ValueKey(url),
                image: _provider(url, w, h),
                fit: widget.fit,
                alignment: widget.alignment,
                filterQuality: FilterQuality.medium,
                gaplessPlayback: true,
                frameBuilder: (context, child, frame, sync) {
                  if (sync || !animate) return child;
                  return AnimatedOpacity(
                    opacity: frame == null ? 0 : 1,
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOut,
                    child: child,
                  );
                },
                errorBuilder: (context, error, stack) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted && _stage == stage) {
                      setState(() => _stage = stage + 1);
                    }
                  });
                  return const SizedBox.shrink();
                },
              ),
            ],
          ),
        );
      },
    );
  }
}
