import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';
import '../theme/app_theme.dart';
import 'common.dart';
import 'poster.dart';

/// Docks the [OperationBar] under [child], so the bar never covers content.
/// Set [safeBottom] when there is no navigation bar below this widget.
class OperationHost extends StatelessWidget {
  final Widget child;
  final bool safeBottom;

  const OperationHost({super.key, required this.child, this.safeBottom = false});

  @override
  Widget build(BuildContext context) {
    final inset = safeBottom ? MediaQuery.viewPaddingOf(context).bottom : 0.0;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 200);
    return Column(
      children: [
        Expanded(child: child),
        AnimatedSize(
          duration: duration,
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: OperationBar(bottomInset: inset),
        ),
      ],
    );
  }
}

class OperationBar extends StatefulWidget {
  /// Extra space under the content, for a system bar below the panel.
  final double bottomInset;

  const OperationBar({super.key, this.bottomInset = 0});

  @override
  State<OperationBar> createState() => _OperationBarState();
}

class _OperationBarState extends State<OperationBar> {
  bool _expanded = false;
  bool _wasRunning = false;

  @override
  Widget build(BuildContext context) {
    final (op, canOpenGame) = context.select((AppState s) =>
        (s.operation, s.canOpenGame));
    final failed = op.message.startsWith('Failed');
    final cancelled = op.message.startsWith('Cancelled');
    if (_wasRunning && !op.running) {
      final ok = !failed && !cancelled;
      WidgetsBinding.instance.addPostFrameCallback((_) =>
          buzz(ok ? HapticFeedback.heavyImpact : HapticFeedback.mediumImpact));
    }
    _wasRunning = op.running;
    if (!op.running && op.message.isEmpty) return const SizedBox.shrink();

    final state = context.read<AppState>();
    final text = context.text;
    final finished = !op.running;
    final showOpen =
        finished && !failed && !cancelled && canOpenGame;

    final details = <String>[
      if (op.total > 1)
        'Item ${math.min(op.done + 1, op.total)} of ${op.total}',
      if (op.stepLabel.isNotEmpty) op.stepLabel,
      if (op.stepTotal > 0) 'Step ${op.step} of ${op.stepTotal}',
    ].join(' · ');

    final Widget leading;
    if (op.running) {
      leading = const SizedBox(
        width: 20,
        height: 20,
        child: CircularProgressIndicator(strokeWidth: 2.5, color: kAccent),
      );
    } else if (failed) {
      leading = const Icon(Icons.error_outline_rounded, color: Color(0xFFFF8A7A));
    } else if (cancelled) {
      leading = const Icon(Icons.block_rounded, color: kPaper);
    } else {
      leading = const Icon(Icons.check_circle_outline_rounded, color: kPaper);
    }

    final stripe = op.running
        ? kAccent
        : failed
            ? const Color(0xFFFF8A7A)
            : kPaper;
    final fraction = op.total <= 0 && op.stepTotal <= 0
        ? null
        : op.overallFraction;
    final smooth = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 250);

    return Semantics(
      liveRegion: true,
      child: Material(
        color: context.panel,
        elevation: 0,
        child: InkWell(
          onTap: () => setState(() => _expanded = !_expanded),
          child: Container(
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: stripe, width: 4)),
            ),
            padding: EdgeInsets.fromLTRB(
                12, 12, finished ? 4 : 16, 12 + widget.bottomInset),
            child: Row(
              children: [
                leading,
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        op.message.isEmpty ? 'Working' : op.message,
                        // A second line says what could not be put back.
                        maxLines: _expanded
                            ? null
                            : op.message.contains('\n')
                                ? 3
                                : 1,
                        overflow: _expanded
                            ? TextOverflow.visible
                            : TextOverflow.ellipsis,
                        style: text.bodyMedium
                            ?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: context.onPanel),
                      ),
                      if (op.running && details.isNotEmpty)
                        Text(
                          details,
                          maxLines: _expanded ? null : 1,
                          overflow: _expanded
                              ? TextOverflow.visible
                              : TextOverflow.ellipsis,
                          style: text.bodySmall
                              ?.copyWith(color: context.onPanelMuted),
                        ),
                      if (showOpen) ...[
                        const SizedBox(height: 8),
                        PanelButton(
                          label: 'Open game',
                          onPressed: () => state.openGame(),
                        ),
                      ],
                      if (op.running) ...[
                        const SizedBox(height: 8),
                        if (fraction == null)
                          const LinearProgressIndicator(
                            color: kAccent,
                            backgroundColor: Color(0xFF3A362D),
                          )
                        else
                          TweenAnimationBuilder<double>(
                            tween: Tween<double>(end: fraction),
                            duration: smooth,
                            curve: Curves.easeOutCubic,
                            builder: (context, v, _) => LinearProgressIndicator(
                              value: v,
                              color: kAccent,
                              backgroundColor: const Color(0xFF3A362D),
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
                if (finished)
                  IconButton(
                    tooltip: 'Dismiss',
                    style: IconButton.styleFrom(foregroundColor: kPaper),
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () {
                      setState(() => _expanded = false);
                      context.read<AppState>().dismissOperation();
                    },
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
