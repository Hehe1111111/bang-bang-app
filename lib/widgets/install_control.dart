import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../state/app_state.dart';
import '../theme/app_theme.dart';
import 'common.dart';
import 'poster.dart';

/// Everything that can be done with one skin or extra, in one place that never
/// changes height: Install, then its own progress, a short check, and a split
/// button to reinstall or restore.
class InstallControl extends StatefulWidget {
  final bool active;

  /// Installed, but a fixed package is out.
  final bool outdated;
  final bool unavailable;
  final bool enabled;

  /// The running operation when it works on this item.
  final OperationState? progress;

  /// The last operation was for this item and went well.
  final bool finished;
  final VoidCallback? onInstall;
  final VoidCallback? onRestore;

  const InstallControl({
    super.key,
    this.active = false,
    this.outdated = false,
    this.unavailable = false,
    this.enabled = true,
    this.progress,
    this.finished = false,
    this.onInstall,
    this.onRestore,
  });

  static const width = 98.0;
  static const height = 48.0;

  @override
  State<InstallControl> createState() => _InstallControlState();
}

class _InstallControlState extends State<InstallControl>
    with SingleTickerProviderStateMixin {
  /// Runs while the check shows. It is a message, not decoration, so it takes
  /// as long without animations.
  late final _check = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1300),
    animationBehavior: AnimationBehavior.preserve,
  )..addStatusListener((status) {
      if (status.isCompleted && mounted) setState(() {});
    });

  @override
  void didUpdateWidget(InstallControl old) {
    super.didUpdateWidget(old);
    if (widget.progress != null) {
      _check.stop();
    } else if (old.progress != null && widget.finished && widget.active) {
      _check.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _check.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final duration = context.motion(200);
    return SmoothSize(
      alignment: Alignment.centerRight,
      child: AnimatedSwitcher(
        duration: duration,
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        // The old face takes the new one's size, so only SmoothSize moves.
        layoutBuilder: (current, previous) => Stack(
          fit: StackFit.passthrough,
          children: [
            for (final child in previous) Positioned.fill(child: child),
            if (current != null) current,
          ],
        ),
        child: _face(),
      ),
    );
  }

  Widget _face() {
    final install = widget.enabled ? widget.onInstall : null;
    if (widget.progress case final progress?) {
      return _Progress(key: const ValueKey('progress'), operation: progress);
    }
    if (_check.isAnimating) return const _Check(key: ValueKey('check'));
    if (widget.active) {
      final restore = _Segment(
        icon: Icons.undo_rounded,
        tooltip: 'Restore',
        onPressed: widget.enabled ? widget.onRestore : null,
      );
      if (widget.outdated) {
        return Row(
          key: const ValueKey('update'),
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              fit: FlexFit.loose,
              child: PanelButton(label: 'Update', onPressed: install),
            ),
            const SizedBox(width: 2),
            SizedBox(width: InstallControl.height, child: restore),
          ],
        );
      }
      return SizedBox(
        key: const ValueKey('active'),
        width: InstallControl.width,
        child: Row(
          children: [
            Expanded(
              child: _Segment(
                icon: Icons.refresh_rounded,
                tooltip: 'Reinstall',
                onPressed: install,
              ),
            ),
            const SizedBox(width: 2),
            Expanded(child: restore),
          ],
        ),
      );
    }
    return PanelButton(
      key: ValueKey(widget.unavailable),
      label: widget.unavailable ? 'Unavailable' : 'Install',
      onPressed: widget.unavailable ? null : install,
    );
  }
}

/// One half of the split button.
class _Segment extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  const _Segment(
      {required this.icon, required this.tooltip, required this.onPressed});

  @override
  Widget build(BuildContext context) => PressScale(
        enabled: onPressed != null,
        child: IconButton(
          tooltip: tooltip,
          style: IconButton.styleFrom(
            minimumSize:
                const Size(InstallControl.height, InstallControl.height),
            backgroundColor: kPaper,
            foregroundColor: kInk,
            disabledBackgroundColor: kPanelDisabled,
            disabledForegroundColor: kMutedDark,
          ),
          onPressed: onPressed == null
              ? null
              : () {
                  buzz(HapticFeedback.lightImpact);
                  onPressed!();
                },
          icon: Icon(icon, size: 22),
        ),
      );
}

/// The button filling up with the step and percentage on it.
class _Progress extends StatelessWidget {
  final OperationState operation;

  const _Progress({super.key, required this.operation});

  static IconData _icon(InstallStep step) => switch (step) {
        InstallStep.preparing ||
        InstallStep.downloading =>
          Icons.download_rounded,
        InstallStep.checking => Icons.verified_outlined,
        InstallStep.staging => Icons.inventory_2_outlined,
        InstallStep.applying => Icons.auto_fix_high_rounded,
      };

  @override
  Widget build(BuildContext context) {
    final step = operation.step;
    return Semantics(
      label: operation.message,
      value: step == null ? null : '${(operation.part * 100).round()}%',
      excludeSemantics: true,
      child: SizedBox(
        width: InstallControl.width,
        height: InstallControl.height,
        child: step == null
            ? const ColoredBox(
                color: kTrack,
                child: Center(
                  child: SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(
                        strokeWidth: 2.5, color: kPaper),
                  ),
                ),
              )
            : TweenAnimationBuilder<double>(
                tween: Tween(end: operation.part),
                duration: context.motion(300),
                curve: Curves.easeOutCubic,
                builder: (context, value, _) => Stack(
                  fit: StackFit.expand,
                  children: [
                    _layer(step, value, kTrack, kPaper),
                    // The same face in ink, cut where the fill ends, so the
                    // text stays readable on both sides of the edge.
                    ClipRect(
                      clipper: _LeftPart(value),
                      child: _layer(step, value, kAccent, kInk),
                    ),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _layer(InstallStep step, double value, Color fill, Color ink) =>
      ColoredBox(
        color: fill,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PopSwitcher(
                child: Icon(_icon(step),
                    key: ValueKey(_icon(step)), size: 20, color: ink),
              ),
              const SizedBox(width: 6),
              Text(
                '${(value * 100).round()}%',
                style: archivo(15, weight: 800, height: 1.2, color: ink)
                    .copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()]),
              ),
            ],
          ),
        ),
      );
}

class _LeftPart extends CustomClipper<Rect> {
  final double part;

  const _LeftPart(this.part);

  @override
  Rect getClip(Size size) => Offset.zero & Size(size.width * part, size.height);

  @override
  bool shouldReclip(_LeftPart old) => old.part != part;
}

class _Check extends StatelessWidget {
  const _Check({super.key});

  @override
  Widget build(BuildContext context) => SizedBox(
        width: InstallControl.width,
        height: InstallControl.height,
        child: ColoredBox(
          color: kPaper,
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.4, end: 1),
            duration: context.motion(320),
            curve: Curves.easeOutBack,
            builder: (_, scale, child) =>
                Transform.scale(scale: scale, child: child),
            child: const Icon(Icons.check_rounded,
                size: 26, color: kInk, semanticLabel: 'Installed'),
          ),
        ),
      );
}
