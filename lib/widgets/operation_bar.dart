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

  const OperationHost(
      {super.key, required this.child, this.safeBottom = false});

  @override
  Widget build(BuildContext context) => Column(
        children: [
          Expanded(child: child),
          SmoothSize(
            child: OperationBar(
                bottomInset:
                    safeBottom ? MediaQuery.viewPaddingOf(context).bottom : 0),
          ),
        ],
      );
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

  void _dismiss() {
    _expanded = false;
    context.read<AppState>().dismissOperation();
  }

  @override
  Widget build(BuildContext context) {
    final (op, canOpenGame) =
        context.select((AppState s) => (s.operation, s.canOpenGame));
    final done = op.outcome == OpOutcome.done;
    // The page below this one has a bar too: only the visible one may buzz.
    if (_wasRunning &&
        !op.running &&
        (ModalRoute.of(context)?.isCurrent ?? true)) {
      buzz(done ? HapticFeedback.heavyImpact : HapticFeedback.mediumImpact);
    }
    if (!_wasRunning && op.running) _expanded = false;
    _wasRunning = op.running;
    if (!op.running && op.outcome == null) {
      return const SizedBox(width: double.infinity);
    }

    final failed = op.outcome == OpOutcome.failed;
    final (IconData, Color)? mark = switch (op.outcome) {
      null => null,
      OpOutcome.done => (Icons.check_circle_outline_rounded, kPaper),
      OpOutcome.failed => (Icons.error_outline_rounded, kErrorOnPanel),
      OpOutcome.cancelled => (Icons.block_rounded, kPaper),
    };
    final stripe = op.running
        ? kAccent
        : failed
            ? kErrorOnPanel
            : kPaper;
    final details = [
      if (op.total > 1) '${op.done + 1} of ${op.total}',
      if (op.detail.isNotEmpty) op.detail,
    ].join(' · ');

    final openGame = PanelButton(
        label: 'Open game', onPressed: context.read<AppState>().openGame);

    final bar = Semantics(
      liveRegion: true,
      child: Material(
        color: context.panel,
        child: InkWell(
          onTap: () => setState(() => _expanded = !_expanded),
          child: AnimatedContainer(
            duration: context.motion(200),
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: stripe, width: 4)),
            ),
            padding: EdgeInsets.fromLTRB(
                12, 8, op.running ? 16 : 4, 8 + widget.bottomInset),
            child: LayoutBuilder(builder: (context, c) {
              // Text and button share a row while they fit.
              final oneRow = c.maxWidth >= 320 &&
                  MediaQuery.textScalerOf(context).scale(10) <= 11.5;
              return Row(
                children: [
                  SizedBox.square(
                    dimension: 24,
                    child: PopSwitcher(
                      child: mark == null
                          ? const Padding(
                              key: ValueKey('running'),
                              padding: EdgeInsets.all(2),
                              child: SizedBox.square(
                                dimension: 20,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2.5, color: kAccent),
                              ),
                            )
                          : Icon(mark.$1,
                              key: ValueKey(mark.$1), color: mark.$2),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: FadeOnChange(
                        value: op.running,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              op.message,
                              // Later lines say what could not be done.
                              maxLines: _expanded
                                  ? null
                                  : op.running
                                      ? 1
                                      : op.message.contains('\n')
                                          ? 3
                                          : 2,
                              overflow:
                                  _expanded ? null : TextOverflow.ellipsis,
                              style: context.text.bodyMedium?.copyWith(
                                  height: 1.3,
                                  fontWeight: FontWeight.w700,
                                  color: context.onPanel),
                            ),
                            if (op.running && details.isNotEmpty)
                              Text(
                                details,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.text.bodySmall
                                    ?.copyWith(color: context.onPanelMuted),
                              ),
                            if (op.running) ...[
                              const SizedBox(height: 6),
                              _Line(value: op.fraction),
                            ],
                            if (done && canOpenGame && !oneRow)
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: openGame,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (done && canOpenGame && oneRow)
                    Padding(
                      padding: const EdgeInsets.only(left: 12),
                      child: openGame,
                    ),
                  if (!op.running)
                    IconButton(
                      tooltip: 'Dismiss',
                      style: IconButton.styleFrom(foregroundColor: kPaper),
                      icon: const Icon(Icons.close_rounded),
                      onPressed: _dismiss,
                    ),
                ],
              );
            }),
          ),
        ),
      ),
    );

    return Dismissible(
      key: const ValueKey('operation'),
      direction:
          op.running ? DismissDirection.none : DismissDirection.horizontal,
      resizeDuration: null,
      onDismissed: (_) => _dismiss(),
      child: bar,
    );
  }
}

class _Line extends StatelessWidget {
  final double? value;

  const _Line({required this.value});

  @override
  Widget build(BuildContext context) => value == null
      ? const LinearProgressIndicator(color: kAccent, backgroundColor: kTrack)
      : TweenAnimationBuilder<double>(
          tween: Tween(end: value),
          duration: context.motion(300),
          curve: Curves.easeOutCubic,
          builder: (context, v, _) => LinearProgressIndicator(
              value: v, color: kAccent, backgroundColor: kTrack),
        );
}
