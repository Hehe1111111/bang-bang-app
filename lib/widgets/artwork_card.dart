import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';
import 'app_image.dart';
import 'common.dart';
import 'poster.dart';

/// Skin row: art on top, ink panel below with name, size and build date,
/// a warning when needed, the Install button and an optional save toggle.
/// Pure widget: all state comes in through parameters.
class ArtworkCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final String imageUrl;
  final String meta;
  final bool metaWarn;
  final String warning;
  final String description;
  final String actionLabel;
  final bool active;

  /// Installed, but a fixed package is out.
  final bool outdated;
  final bool unavailable;

  /// Quieter look for items that cannot be installed at all.
  final bool quiet;
  final bool busy;
  final double? progress;
  final String progressLabel;
  final bool enabled;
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
    this.metaWarn = false,
    this.warning = '',
    this.description = '',
    this.actionLabel = 'Install',
    this.active = false,
    this.outdated = false,
    this.unavailable = false,
    this.quiet = false,
    this.busy = false,
    this.progress,
    this.progressLabel = '',
    this.enabled = true,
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
    final showMeta = meta.isNotEmpty;

    return Material(
      color: context.panel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: 2.5,
            child: Stack(
              fit: StackFit.expand,
              children: [
                AppImage(url: imageUrl, alignment: kArtAlign),
                if (quiet) const ColoredBox(color: Color(0x8015130F)),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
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
                            color:
                                quiet ? context.onPanelMuted : context.onPanel,
                          ),
                          if (subtitle.isNotEmpty)
                            Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.bodySmall
                                  ?.copyWith(color: context.onPanelMuted),
                            ),
                          if (showMeta)
                            Text(
                              meta,
                              style: text.bodySmall
                                  ?.copyWith(color: context.onPanelMuted),
                            ),
                          if (description.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                description,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: text.bodySmall
                                    ?.copyWith(color: context.onPanelMuted),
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
                    if (!busy) _action(),
                    if (fav != null)
                      _HeartButton(saved: fav, onPressed: onFavorite),
                  ],
                ),
                if (active && onRestore != null && !busy)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: enabled ? onRestore : null,
                      child: const Text('Restore'),
                    ),
                  ),
                if (busy)
                  Padding(
                    padding: const EdgeInsets.only(top: 8, right: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        LinearProgressIndicator(
                          value: progress,
                          color: kAccent,
                          backgroundColor: const Color(0xFF3A362D),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          progressLabel.isEmpty ? 'Working' : progressLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodySmall
                              ?.copyWith(color: context.onPanelMuted),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _action() {
    if (active && outdated && onAction != null) {
      return PanelButton(
        label: 'Update',
        icon: Icons.update_rounded,
        onPressed: enabled ? onAction : null,
      );
    }
    if (active) {
      return PanelButton(
        label: onAction == null ? 'Active' : 'Reinstall',
        icon: Icons.check_rounded,
        quiet: true,
        onPressed: enabled ? onAction : null,
      );
    }
    if (unavailable) {
      return const PanelButton(label: 'Unavailable', onPressed: null);
    }
    return PanelButton(
      label: actionLabel,
      onPressed: enabled ? onAction : null,
    );
  }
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
      style: IconButton.styleFrom(foregroundColor: saved ? kAccent : kPaper),
      icon: ScaleTransition(
        scale: _pop.animate(_c),
        child: Icon(
          saved ? Icons.favorite_rounded : Icons.favorite_border_rounded,
        ),
      ),
    );
  }
}
