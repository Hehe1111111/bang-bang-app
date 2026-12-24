import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../state/app_state.dart';
import '../theme/app_theme.dart';
import 'app_image.dart';
import 'common.dart';
import 'install_control.dart';
import 'poster.dart';

/// Skin row: art on top, ink panel below with name, size and build date,
/// a warning when needed, the install control and an optional save toggle.
/// Pure widget: all state comes in through parameters.
class ArtworkCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final String imageUrl;
  final String meta;
  final String warning;
  final String description;
  final bool active;

  /// Installed, but a fixed package is out.
  final bool outdated;
  final bool unavailable;

  /// Quieter look for items that cannot be installed at all.
  final bool quiet;
  final bool enabled;

  /// The running operation when it works on this skin.
  final OperationState? progress;
  final bool finished;
  final VoidCallback? onAction;
  final VoidCallback? onRestore;
  final bool? favorite;
  final VoidCallback? onFavorite;

  const ArtworkCard({
    super.key,
    required this.title,
    required this.imageUrl,
    this.subtitle = '',
    this.meta = '',
    this.warning = '',
    this.description = '',
    this.active = false,
    this.outdated = false,
    this.unavailable = false,
    this.quiet = false,
    this.enabled = true,
    this.progress,
    this.finished = false,
    this.onAction,
    this.onRestore,
    this.favorite,
    this.onFavorite,
  });

  @override
  Widget build(BuildContext context) {
    final text = context.text;
    final fav = favorite;
    final note = warning;
    final muted = text.bodySmall?.copyWith(color: context.onPanelMuted);
    final line = progress?.detail ?? meta;

    return Material(
      color: context.panel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Art(
            children: [
              AppImage(url: imageUrl, alignment: kArtAlign),
              if (quiet) const ColoredBox(color: Color(0x8015130F)),
              Positioned(top: 8, left: 8, child: ActiveMark(active: active)),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      FitDisplayText(
                        title,
                        maxSize: 24,
                        minSize: 13,
                        width: 70,
                        height: 1.0,
                        color: quiet ? context.onPanelMuted : context.onPanel,
                      ),
                      if (subtitle.isNotEmpty)
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: muted,
                        ),
                      if (line.isNotEmpty)
                        AnimatedSwitcher(
                          duration: context.motion(180),
                          layoutBuilder: (current, previous) => Stack(
                            children: [
                              ...previous,
                              if (current != null) current
                            ],
                          ),
                          child: Text(
                            line,
                            key: ValueKey(progress != null),
                            style: progress == null
                                ? muted
                                : muted?.copyWith(color: context.onPanel),
                          ),
                        ),
                      if (description.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            description,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: muted,
                          ),
                        ),
                      if (note.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Padding(
                                padding: EdgeInsets.only(top: 2, right: 4),
                                child: Icon(Icons.warning_amber_rounded,
                                    size: 16, color: kWarnOnPanel),
                              ),
                              Expanded(
                                child: Text(
                                  note,
                                  style: text.bodySmall?.copyWith(
                                      color: kWarnOnPanel,
                                      fontWeight: FontWeight.w600),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                InstallControl(
                  active: active,
                  outdated: outdated,
                  unavailable: unavailable,
                  enabled: enabled,
                  progress: progress,
                  finished: finished,
                  onInstall: onAction,
                  onRestore: onRestore,
                ),
                if (fav != null)
                  _HeartButton(saved: fav, onPressed: onFavorite),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The art strip of a card. A tap unfolds it to the whole picture and back.
class _Art extends StatefulWidget {
  final List<Widget> children;

  const _Art({required this.children});

  @override
  State<_Art> createState() => _ArtState();
}

class _ArtState extends State<_Art> {
  bool _whole = false;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: _whole ? 'Show less of the art' : 'Show the whole art',
        child: GestureDetector(
          onTap: () {
            buzz(HapticFeedback.selectionClick);
            setState(() => _whole = !_whole);
          },
          child: TweenAnimationBuilder<double>(
            // Just over 16:9, so the image keeps its decoded size.
            tween: Tween(end: _whole ? 1.78 : 2.5),
            duration: context.motion(280),
            curve: Curves.easeInOutCubic,
            builder: (_, aspect, child) =>
                AspectRatio(aspectRatio: aspect, child: child),
            child: Stack(fit: StackFit.expand, children: widget.children),
          ),
        ),
      );
}

/// Heart toggle that pops when the item gets saved.
class _HeartButton extends StatefulWidget {
  final bool saved;
  final VoidCallback? onPressed;

  const _HeartButton({required this.saved, required this.onPressed});

  @override
  State<_HeartButton> createState() => _HeartButtonState();
}

class _HeartButtonState extends State<_HeartButton>
    with SingleTickerProviderStateMixin {
  static final _pop = TweenSequence<double>([
    TweenSequenceItem(
      tween:
          Tween(begin: 1.0, end: 1.35).chain(CurveTween(curve: Curves.easeOut)),
      weight: 40,
    ),
    TweenSequenceItem(
      tween:
          Tween(begin: 1.35, end: 1.0).chain(CurveTween(curve: Curves.easeIn)),
      weight: 60,
    ),
  ]);

  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
  );

  @override
  void didUpdateWidget(_HeartButton old) {
    super.didUpdateWidget(old);
    if (!old.saved &&
        widget.saved &&
        !MediaQuery.disableAnimationsOf(context)) {
      _c.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final saved = widget.saved;
    return IconButton(
      tooltip: saved ? 'Remove from Saved' : 'Save',
      onPressed: widget.onPressed == null
          ? null
          : () {
              buzz(HapticFeedback.lightImpact);
              widget.onPressed!();
            },
      icon: ScaleTransition(
        scale: _pop.animate(_c),
        child: AnimatedSwitcher(
          duration: context.motion(160),
          child: Icon(
            saved ? Icons.favorite_rounded : Icons.favorite_border_rounded,
            key: ValueKey(saved),
            color: saved ? kAccent : kPaper,
          ),
        ),
      ),
    );
  }
}
