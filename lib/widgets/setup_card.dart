import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';
import '../theme/app_theme.dart';
import 'common.dart';

class SetupStep {
  final IconData icon;
  final String title;
  final String message;
  final String actionLabel;
  final VoidCallback? onAction;
  final VoidCallback? onRetry;

  const SetupStep({
    required this.icon,
    required this.title,
    required this.message,
    required this.actionLabel,
    required this.onAction,
    this.onRetry,
  });
}

/// The action that moves Shizuku closer to ready, or null when bound.
({String label, Future<void> Function() run})? shizukuAction(AppState s) {
  switch (s.shizukuState) {
    case 'bound':
      return null;
    case 'no_permission':
      return (label: 'Allow', run: s.requestShizukuPermission);
    case 'waiting':
    case 'stopped':
    case 'blocked':
      return (label: 'Open Shizuku', run: s.openShizuku);
    case 'failed':
      return (label: 'Retry', run: s.bindShizuku);
    case 'connecting':
      return null;
    default:
      return (label: 'Check again', run: s.refreshEnv);
  }
}

String shizukuLabel(AppState s) {
  switch (s.shizukuState) {
    case 'bound':
      return 'Connected';
    case 'no_permission':
      return 'Permission needed';
    case 'connecting':
      return 'Connecting';
    case 'waiting':
      return 'Waiting for binder';
    case 'not_installed':
      return 'Shizuku not installed';
    case 'blocked':
      return 'Permission blocked';
    case 'failed':
      return 'Connection failed';
    default:
      return 'Not running';
  }
}

/// The single next thing the user has to do, or null when ready.
SetupStep? nextSetupStep(AppState s) {
  if (s.isReady) return null;
  if (s.game == null) {
    return SetupStep(
      icon: Icons.sports_esports_outlined,
      title: 'Game not found',
      message: 'Install Mobile Legends: Bang Bang, then check again.',
      actionLabel: 'Check again',
      onAction: () => s.refreshEnv(),
    );
  }
  if (!s.storageGranted) {
    return SetupStep(
      icon: Icons.folder_open_rounded,
      title: 'Allow storage access',
      message: 'Needed to read and write the game files.',
      actionLabel: 'Allow access',
      onAction: () => s.grantStorage(),
    );
  }
  final act = shizukuAction(s);
  if (s.shizukuReady) return null;
  final open = act?.label == 'Open Shizuku';
  return SetupStep(
    icon: Icons.shield_outlined,
    title: shizukuLabel(s),
    message: s.shizukuDetail,
    actionLabel: act?.label ?? '',
    onAction: act?.run,
    onRetry: open ? s.bindShizuku : null,
  );
}

class SetupCard extends StatelessWidget {
  final SetupStep step;

  const SetupCard({super.key, required this.step});

  @override
  Widget build(BuildContext context) {
    final cs = context.colors;
    final button = step.onAction == null
        ? const SizedBox.shrink()
        : PressScale(
            child: FilledButton(
              onPressed: step.onAction,
              child: Text(step.actionLabel),
            ),
          );
    final texts = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(step.title, style: context.text.titleSmall),
        if (step.message.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              step.message,
              style:
                  context.text.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
          ),
      ],
    );
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        border: Border(left: BorderSide(color: context.warning, width: 4)),
      ),
      child: LayoutBuilder(
        builder: (context, c) {
          // Text and button share a row while they fit.
          final oneRow = step.onRetry == null &&
              c.maxWidth >= 340 &&
              MediaQuery.textScalerOf(context).scale(10) <= 11.5;
          final head = Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(step.icon, color: context.warning),
              const SizedBox(width: 12),
              Expanded(child: texts),
              if (oneRow) ...[const SizedBox(width: 12), button],
            ],
          );
          if (oneRow) return head;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              head,
              if (step.onAction != null) const SizedBox(height: 8),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                children: [
                  if (step.onRetry != null)
                    TextButton(
                      onPressed: step.onRetry,
                      child: const Text('Retry'),
                    ),
                  button,
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Shows [SetupCard] only while setup is incomplete.
class SetupBanner extends StatelessWidget {
  final EdgeInsetsGeometry padding;

  const SetupBanner({super.key, this.padding = EdgeInsets.zero});

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    context.select((AppState s) => (
          s.game?.packageName,
          s.storageGranted,
          s.shizukuState,
          s.shizukuDetail
        ));
    final step = nextSetupStep(state);
    final detail = state.shizukuDetail;
    return SmoothSize(
      child: step != null
          ? Padding(padding: padding, child: SetupCard(step: step))
          : detail.contains('If game writes fail')
              ? Padding(padding: padding, child: Text(detail))
              : const SizedBox(width: double.infinity),
    );
  }
}

/// Offers the fixed packages of installed skins in one tap.
class UpdateBanner extends StatelessWidget {
  final EdgeInsetsGeometry padding;

  const UpdateBanner({super.key, this.padding = EdgeInsets.zero});

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final count = context.select((AppState s) => s.outdatedSkins.length);
    final running = context.select((AppState s) => s.operation.running);
    if (count == 0 || !context.select((AppState s) => s.isReady)) {
      return const SmoothSize(child: SizedBox(width: double.infinity));
    }
    return SmoothSize(
      child: Padding(
        padding: padding,
        child: SetupCard(
          step: SetupStep(
            icon: Icons.update_rounded,
            title: count == 1
                ? '1 installed skin was fixed'
                : '$count installed skins were fixed',
            message: 'Update to put the fixed files in the game.',
            actionLabel: count == 1 ? 'Update' : 'Update all',
            onAction: running ? null : state.updateInstalledSkins,
          ),
        ),
      ),
    );
  }
}
