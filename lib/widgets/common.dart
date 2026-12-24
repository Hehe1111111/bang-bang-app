import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../models/catalog.dart';
import '../models/models.dart';
import '../theme/app_theme.dart';
import '../util/format.dart';
import 'app_image.dart';

/// Where the face sits in cover-cropped skin art (near the top centre).
const Alignment kArtAlign = Alignment(0, -0.76);

/// Puts the hero's face near the middle of a tile, which shows about half of
/// the landscape splash.
Alignment heroArtAlign(HeroEntry hero) => Alignment(
    (hero.heroInfo.artFocus * 4 - 2).clamp(-1.0, 1.0).toDouble(), -0.3);

/// Decode height (logical px) of hero art in grid tiles. The detail header
/// shows the same decode first, so the shared element never reloads.
const double kTileDecodeHeight = 240;

/// Haptic tap that never throws (tests, devices without a vibrator).
void buzz(Future<void> Function() kind) {
  kind().catchError((Object _) {});
}

void showSnack(BuildContext context, String message, {VoidCallback? onUndo}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(message),
      persist: false,
      action: onUndo == null
          ? null
          : SnackBarAction(label: 'Undo', onPressed: onUndo),
    ));
}

/// Asks before [action]. False when the dialog was closed any other way.
Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

/// Fades [child] in again whenever [value] changes. When [index] changed too it
/// also glides in from that side, the way the tabs above or below it lie.
class FadeOnChange extends StatefulWidget {
  final Object value;
  final int index;
  final Widget child;
  final bool sliver;

  const FadeOnChange({
    super.key,
    required this.value,
    this.index = 0,
    required this.child,
    this.sliver = false,
  });

  @override
  State<FadeOnChange> createState() => _FadeOnChangeState();
}

class _FadeOnChangeState extends State<FadeOnChange>
    with SingleTickerProviderStateMixin {
  static const _distance = 28.0;

  late final _run = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
    value: 1,
  );
  late final _in = CurvedAnimation(parent: _run, curve: Curves.easeOutCubic);
  late final _fade = Tween(begin: 0.3, end: 1.0).animate(_in);
  double _from = 0;

  @override
  void didUpdateWidget(FadeOnChange old) {
    super.didUpdateWidget(old);
    if (old.value == widget.value && old.index == widget.index) return;
    if (MediaQuery.disableAnimationsOf(context)) return;
    _from = (widget.index - old.index).sign * _distance;
    _run.forward(from: 0);
  }

  @override
  void dispose() {
    _in.dispose();
    _run.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _in,
        child: widget.sliver
            ? SliverFadeTransition(opacity: _fade, sliver: widget.child)
            : FadeTransition(opacity: _fade, child: widget.child),
        builder: (context, child) {
          final dx = _from * (1 - _in.value);
          return widget.sliver
              ? _SliverShift(dx: dx, sliver: child!)
              : Transform.translate(offset: Offset(dx, 0), child: child);
        },
      );
}

/// Transform.translate for a sliver, sideways only.
class _SliverShift extends SingleChildRenderObjectWidget {
  final double dx;

  const _SliverShift({required this.dx, required Widget sliver})
      : super(child: sliver);

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSliverShift(dx);

  @override
  void updateRenderObject(BuildContext context, _RenderSliverShift render) =>
      render.dx = dx;
}

class _RenderSliverShift extends RenderProxySliver {
  double _dx;

  _RenderSliverShift(this._dx);

  set dx(double value) {
    if (value == _dx) return;
    _dx = value;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      super.paint(context, offset.translate(_dx, 0));

  @override
  void applyPaintTransform(RenderObject child, Matrix4 transform) {
    super.applyPaintTransform(child, transform);
    transform.translateByDouble(_dx, 0, 0, 1);
  }
}

/// A sideways flick on [child] goes to the next or previous tab.
class FlickTabs extends StatelessWidget {
  final int count;
  final int selected;
  final ValueChanged<int> onSelected;
  final Widget child;

  const FlickTabs({
    super.key,
    required this.count,
    required this.selected,
    required this.onSelected,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => GestureDetector(
        // The tabs themselves are there for screen readers.
        excludeFromSemantics: true,
        onHorizontalDragEnd: (drag) {
          final speed = drag.primaryVelocity ?? 0;
          final to = selected - speed.sign.toInt();
          if (speed.abs() < 300 || to < 0 || to >= count) return;
          buzz(HapticFeedback.selectionClick);
          onSelected(to);
        },
        child: child,
      );
}

/// Fades [child] in once, when it first shows.
class FadeIn extends StatelessWidget {
  final Widget child;

  const FadeIn({super.key, required this.child});

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: context.motion(260),
        curve: Curves.easeOutCubic,
        builder: (_, value, child) => Opacity(
          opacity: value,
          child: Transform.translate(
              offset: Offset(0, 12 * (1 - value)), child: child),
        ),
        child: child,
      );
}

/// Scales its child down a little while it is pressed. Does not draw a
/// ripple. Calls [onTap] when given; otherwise it only watches the touch, so
/// it can sit around a button that handles the tap itself.
class PressScale extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final bool enabled;

  const PressScale({
    super.key,
    required this.child,
    this.onTap,
    this.enabled = true,
  });

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> {
  bool _down = false;
  Offset _start = Offset.zero;

  void _set(bool v) {
    if (_down != v && mounted) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final on = widget.enabled && !MediaQuery.disableAnimationsOf(context);
    // Down at once, back up softly.
    final child = AnimatedScale(
      scale: on && _down ? 0.97 : 1,
      duration: Duration(milliseconds: _down ? 90 : 220),
      curve: Curves.easeOutCubic,
      child: widget.child,
    );
    // Raw pointers, so even a quick tap shows. Moving (a scroll) lets go.
    return Listener(
      onPointerDown: (e) {
        _start = e.position;
        _set(true);
      },
      onPointerMove: (e) {
        if ((e.position - _start).distance > 10) _set(false);
      },
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: widget.onTap == null
          ? child
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onTap,
              child: child,
            ),
    );
  }
}

/// Fades and grows its child in or out when the child's key changes.
class PopSwitcher extends StatelessWidget {
  final Widget child;
  final Alignment alignment;

  const PopSwitcher(
      {super.key, required this.child, this.alignment = Alignment.center});

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
        duration: context.motion(200),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        layoutBuilder: (current, previous) => Stack(
          alignment: alignment,
          children: [...previous, if (current != null) current],
        ),
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween(begin: 0.7, end: 1.0).animate(animation),
            alignment: alignment,
            child: child,
          ),
        ),
        child: child,
      );
}

/// Follows its child's size smoothly. Without animations it is left out: a
/// zero-length AnimatedSize asserts.
class SmoothSize extends StatelessWidget {
  final Widget child;
  final Alignment alignment;

  const SmoothSize(
      {super.key, required this.child, this.alignment = Alignment.topCenter});

  @override
  Widget build(BuildContext context) => MediaQuery.disableAnimationsOf(context)
      ? child
      : AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: alignment,
          child: child,
        );
}

/// Official splash first, then bundled hero art, skin images and the icon.
String heroArtwork(HeroEntry hero) {
  if (isUsableImageUrl(hero.heroInfo.art)) return hero.heroInfo.art;
  // Older Dori catalogs only have an image for Seabreeze Whimsy.
  if (hero.heroInfo.id == 134 && hero.heroInfo.name.toLowerCase() == 'dori') {
    return doriBaseArtwork;
  }
  for (final s in hero.skins) {
    if (isUsableImageUrl(s.image)) return s.image;
  }
  return hero.heroInfo.portraitIcon;
}

/// Width over height of the file behind [heroArtwork].
double heroArtAspect(HeroEntry hero) {
  final art = heroArtwork(hero);
  if (art == doriBaseArtwork) return 240 / 390;
  return art == hero.heroInfo.portraitIcon ? 1 : 16 / 9;
}

/// One quiet metadata line for a package link, plus a warning note when the
/// package is partial, old, missing or has no link.
({String text, String note}) packageMeta(PackageInfo? pkg, String sc) {
  if (sc.isEmpty) {
    return (text: '', note: 'No package for this item');
  }
  if (pkg == null) {
    return (text: 'Not in library index', note: '');
  }
  final text = [
    if (pkg.available) formatBytes(pkg.size),
    if (pkg.built.isNotEmpty) 'built ${formatBuilt(pkg.built)}',
  ].join(', ');
  final note = switch (pkg.health) {
    PackageHealth.partial => 'Partial package',
    PackageHealth.old => 'Older build',
    PackageHealth.missing => 'Unavailable',
    PackageHealth.good => '',
  };
  return (text: text, note: note);
}

/// Opens a detail page; no slide when the system asks for no animation.
Route<void> detailRoute(BuildContext context, Widget page) {
  if (MediaQuery.disableAnimationsOf(context)) {
    return PageRouteBuilder<void>(
      pageBuilder: (_, __, ___) => page,
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
    );
  }
  return MaterialPageRoute<void>(builder: (_) => page);
}

/// Keeps a sliver to a readable column on wide screens.
Widget sliverCentered(Widget sliver, {double maxWidth = 640}) {
  return SliverLayoutBuilder(
    builder: (context, c) {
      final side = math.max(0.0, (c.crossAxisExtent - maxWidth) / 2);
      return SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: side),
        sliver: sliver,
      );
    },
  );
}

/// Subtle dark scrim at the bottom so white text on artwork stays readable.
class Scrim extends StatelessWidget {
  const Scrim({super.key});

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: [0.45, 1.0],
          colors: [Color(0x0015130F), Color(0xCC15130F)],
        ),
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.message = '',
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.colors;
    return Center(
      child: FadeIn(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 40, color: cs.onSurfaceVariant),
              const SizedBox(height: 16),
              Text(
                title,
                textAlign: TextAlign.center,
                style: context.text.titleMedium,
              ),
              if (message.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: context.text.bodyMedium
                      ?.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
              if (actionLabel != null && onAction != null) ...[
                const SizedBox(height: 24),
                PressScale(
                  child: FilledButton(
                      onPressed: onAction, child: Text(actionLabel!)),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
