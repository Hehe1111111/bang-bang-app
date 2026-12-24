import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';
import 'app_image.dart';
import 'common.dart';

/// Uppercase poster title. Wraps to [maxLines], then shrinks until it fits
/// the width (and height, when bounded). Never overflows.
class FitDisplayText extends StatelessWidget {
  final String text;
  final double maxSize;
  final double minSize;
  final int maxLines;
  final double width;
  final double height;
  final Color? color;
  final TextAlign align;

  const FitDisplayText(
    this.text, {
    super.key,
    required this.maxSize,
    this.minSize = 14,
    this.maxLines = 2,
    this.width = 62,
    this.height = 0.88,
    this.color,
    this.align = TextAlign.start,
  });

  @override
  Widget build(BuildContext context) {
    final label = text.toUpperCase();
    final scaler = MediaQuery.textScalerOf(context);
    final dir = Directionality.of(context);
    final defaultColor = DefaultTextStyle.of(context).style.color;

    return LayoutBuilder(
      builder: (context, c) {
        final maxW = c.maxWidth;
        final maxH = c.maxHeight;
        var size = maxSize;
        if (maxW.isFinite) {
          final words =
              label.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
          bool fits(double s) {
            TextPainter paint(String t, int? lines) => TextPainter(
                  text: TextSpan(
                    text: t,
                    style: displayStyle(s,
                        color: color ?? defaultColor,
                        height: height,
                        width: width),
                  ),
                  textDirection: dir,
                  textScaler: scaler,
                  maxLines: lines,
                )..layout(maxWidth: maxW);
            for (final w in words) {
              final p = paint(w, 1);
              if (p.didExceedMaxLines || p.width > maxW + 0.5) return false;
            }
            final p = paint(label, maxLines);
            if (p.didExceedMaxLines) return false;
            return !(maxH.isFinite && p.height > maxH);
          }

          while (size > minSize && !fits(size)) {
            size = size * 0.93;
          }
          if (size < minSize) size = minSize;
        }
        return Text(
          label,
          maxLines: maxLines,
          overflow: TextOverflow.ellipsis,
          textAlign: align,
          style: displayStyle(size, color: color, height: height, width: width),
        );
      },
    );
  }
}

/// Horizontal strip of text tabs with one sliding underline.
///
/// Every label gets its bold width, so nothing shifts when the selection
/// changes. The first label sits on the 16 px page margin, gaps are 24 px,
/// and the strip scrolls edge to edge, centring the selected tab.
class UnderlineTabs extends StatefulWidget {
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelected;

  const UnderlineTabs({
    super.key,
    required this.labels,
    required this.selected,
    required this.onSelected,
  });

  @override
  State<UnderlineTabs> createState() => _UnderlineTabsState();
}

class _UnderlineTabsState extends State<UnderlineTabs> {
  static const _margin = 16.0;
  static const _gap = 24.0;
  static const _height = 48.0;
  static const _slide = Duration(milliseconds: 220);

  final _scroll = ScrollController();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Again on every size change: the first frame can be zero wide.
    MediaQuery.sizeOf(context);
    WidgetsBinding.instance.addPostFrameCallback((_) => _centre(false));
  }

  @override
  void didUpdateWidget(UnderlineTabs old) {
    super.didUpdateWidget(old);
    if (old.selected != widget.selected) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _centre(true));
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  int get _sel => widget.selected.clamp(0, widget.labels.length - 1).toInt();

  /// Bold width of each label at the current text scale.
  List<double> _widths(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    return [for (final label in widget.labels) _boldWidth(label, scaler)];
  }

  static double _boldWidth(String label, TextScaler scaler) {
    final p = TextPainter(
      text: TextSpan(text: label, style: archivo(15, weight: 800, height: 1.2)),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    final w = p.width.ceilToDouble();
    p.dispose();
    return w;
  }

  /// Left edge of each tab's touch area, then the total content width.
  List<double> _starts(List<double> widths) {
    var x = _margin - _gap / 2;
    final starts = <double>[];
    for (final w in widths) {
      starts.add(x);
      x += w + _gap;
    }
    return [...starts, x + _margin - _gap / 2];
  }

  void _centre(bool animate) {
    if (!mounted || !_scroll.hasClients || widget.labels.isEmpty) return;
    final widths = _widths(context);
    final starts = _starts(widths);
    final centre = starts[_sel] + (widths[_sel] + _gap) / 2;
    final pos = _scroll.position;
    final target = (centre - pos.viewportDimension / 2)
        .clamp(0.0, pos.maxScrollExtent)
        .toDouble();
    if (animate && !MediaQuery.disableAnimationsOf(context)) {
      _scroll.animateTo(target, duration: _slide, curve: Curves.easeOutCubic);
    } else {
      _scroll.jumpTo(target);
    }
  }

  void _tap(int i) {
    if (i != widget.selected) buzz(HapticFeedback.selectionClick);
    widget.onSelected(i);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.labels.isEmpty) return const SizedBox.shrink();
    final cs = context.colors;
    final widths = _widths(context);
    final starts = _starts(widths);
    final sel = _sel;
    final duration = context.motion(_slide.inMilliseconds);

    return SizedBox(
      height: _height,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        controller: _scroll,
        child: SizedBox(
          width: starts.last,
          height: _height,
          child: Stack(
            children: [
              for (var i = 0; i < widths.length; i++)
                Positioned(
                  left: starts[i],
                  top: 0,
                  width: widths[i] + _gap,
                  height: _height,
                  child: Semantics(
                    button: true,
                    selected: i == sel,
                    onTap: () => _tap(i),
                    label: widget.labels[i],
                    excludeSemantics: true,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _tap(i),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Padding(
                          padding: const EdgeInsets.only(left: _gap / 2),
                          child: SizedBox(
                            key: ValueKey('tab-$i'),
                            width: widths[i],
                            child: AnimatedDefaultTextStyle(
                              duration: duration,
                              style: archivo(
                                15,
                                weight: i == sel ? 800 : 600,
                                height: 1.2,
                                color: i == sel
                                    ? cs.onSurface
                                    : cs.onSurfaceVariant,
                              ),
                              child: Text(
                                widget.labels[i],
                                maxLines: 1,
                                softWrap: false,
                                overflow: TextOverflow.visible,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              AnimatedPositioned(
                duration: duration,
                curve: Curves.easeOutCubic,
                left: starts[sel] + _gap / 2,
                width: widths[sel],
                bottom: 0,
                height: 3,
                child: ColoredBox(
                  key: const ValueKey('tabs-underline'),
                  color: context.accent,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Accent action button for use on ink panels.
class PanelButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;

  const PanelButton({
    super.key,
    required this.label,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final style = FilledButton.styleFrom(
      minimumSize: const Size(98, 48),
      backgroundColor: kAccent,
      foregroundColor: kInk,
      disabledBackgroundColor: kPanelDisabled,
      disabledForegroundColor: kMutedDark,
      shape: const RoundedRectangleBorder(),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      textStyle: archivo(15, weight: 800, height: 1.2),
    );
    final tap = onPressed;
    final press = tap == null
        ? null
        : () {
            buzz(HapticFeedback.lightImpact);
            tap();
          };
    return PressScale(
      enabled: tap != null,
      child: FilledButton(
        onPressed: press,
        style: style,
        child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    );
  }
}

/// The orange square on art whose skin or extra is in the game.
class ActiveMark extends StatelessWidget {
  final bool active;

  const ActiveMark({super.key, required this.active});

  @override
  Widget build(BuildContext context) => PopSwitcher(
        child: SizedBox.square(
          key: ValueKey(active),
          dimension: 12,
          child: active
              ? DecoratedBox(
                  decoration: BoxDecoration(
                    color: kAccent,
                    border: Border.all(color: kPaper, width: 2),
                  ),
                )
              : null,
        ),
      );
}

/// Full-bleed art tile: name on the art, optional [caption] above it, count
/// tag and mark.
class ArtTile extends StatelessWidget {
  final String imageUrl;
  final String title;
  final String caption;
  final String? tag;
  final bool active;
  final VoidCallback? onTap;

  /// Shared element tag for the move to a detail page.
  final Object? heroTag;
  final double sourceAspect;
  final Alignment alignment;
  final double? decodeHeight;
  final String semanticsLabel;

  const ArtTile({
    super.key,
    required this.imageUrl,
    required this.title,
    this.caption = '',
    this.tag,
    this.active = false,
    this.onTap,
    this.heroTag,
    this.sourceAspect = 16 / 9,
    this.alignment = kArtAlign,
    this.decodeHeight,
    this.semanticsLabel = '',
  });

  @override
  Widget build(BuildContext context) {
    final animate = !MediaQuery.disableAnimationsOf(context);
    Widget art = AppImage(
      url: imageUrl,
      alignment: alignment,
      sourceAspect: sourceAspect,
      decodeHeight: decodeHeight,
    );
    if (heroTag != null && animate) {
      art = Hero(
        tag: heroTag!,
        // Same decode as the tile, so the flight never reloads the image.
        flightShuttleBuilder: (_, __, ___, ____, _____) => AppImage(
          url: imageUrl,
          alignment: alignment,
          sourceAspect: sourceAspect,
          decodeHeight: kTileDecodeHeight,
        ),
        child: art,
      );
    }

    return Semantics(
      button: onTap != null,
      onTap: onTap,
      label: semanticsLabel.isEmpty ? title : semanticsLabel,
      excludeSemantics: true,
      child: PressScale(
        enabled: onTap != null,
        onTap: onTap,
        child: Material(
          color: context.colors.surfaceContainerHigh,
          child: Stack(
            fit: StackFit.expand,
            children: [
              art,
              const Positioned.fill(child: Scrim()),
              Positioned(
                left: 10,
                right: 10,
                bottom: 8,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (caption.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Text(
                          caption,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: archivo(13,
                              weight: 700, height: 1.2, color: kPaper),
                        ),
                      ),
                    FitDisplayText(
                      title,
                      maxSize: caption.isEmpty ? 36 : 28,
                      minSize: 14,
                      color: Colors.white,
                    ),
                  ],
                ),
              ),
              if (tag != null)
                Positioned(
                  top: 8,
                  right: 8,
                  child: Container(
                    color: kPaper,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    child: Text(
                      tag!,
                      style: archivo(13, weight: 700, height: 1.2, color: kInk),
                    ),
                  ),
                ),
              Positioned(
                top: 8,
                left: 8,
                child: ActiveMark(active: active),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
