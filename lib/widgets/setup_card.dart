import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';
import '../theme/app_theme.dart';

class SetupStep {
  final IconData icon;
  final String title;
  final String message;
  final String actionLabel;
  final VoidCallback onAction;

  const SetupStep({
    required this.icon,
    required this.title,
    required this.message,
    required this.actionLabel,
    required this.onAction,
  });
}

/// The action that moves Shizuku closer to ready, or null when bound.
({String label, Future<void> Function() run})? shizukuAction(AppState s) {
  switch (s.shizukuState) {
    case 'bound':
      return null;
    case 'no_permission':
      return (label: 'Allow', run: s.requestShizukuPermission);
    case 'idle':
    case 'failed':
      return (label: 'Connect', run: s.bindShizuku);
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
    case 'idle':
      return 'Not connected';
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
  if (act == null) return null;
  final detail = s.shizukuDetail;
  final String title;
  final String fallback;
  switch (s.shizukuState) {
    case 'no_permission':
      title = 'Allow Shizuku';
      fallback = 'Bang Bang needs permission from Shizuku.';
    case 'idle':
    case 'failed':
      title = 'Connect Shizuku';
      fallback = 'Connect to the running Shizuku service.';
    default:
      title = 'Start Shizuku';
      fallback = 'Shizuku is not running. Start it, then check again.';
  }
  return SetupStep(
    icon: Icons.shield_outlined,
    title: title,
    message: detail.isEmpty ? fallback : detail,
    actionLabel: act.label,
    onAction: () => act.run(),
  );
}

class SetupCard extends StatelessWidget {
  final SetupStep step;

  const SetupCard({super.key, required this.step});

  @override
  Widget build(BuildContext context) {
    final cs = context.colors;
    final button = FilledButton(
      onPressed: step.onAction,
      child: Text(step.actionLabel),
    );
    final texts = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(step.title, style: context.text.titleSmall),
        const SizedBox(height: 2),
        Text(
          step.message,
          style: context.text.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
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
          final oneRow = c.maxWidth >= 340 &&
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
              const SizedBox(height: 8),
              Align(alignment: Alignment.centerRight, child: button),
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
    final step = nextSetupStep(context.watch<AppState>());
    if (step == null) return const SizedBox.shrink();
    return Padding(padding: padding, child: SetupCard(step: step));
  }
}
