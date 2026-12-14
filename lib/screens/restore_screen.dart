import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/operation_bar.dart';

/// Pushed from Settings: advanced restore, Shizuku guide and install history.
class RestoreScreen extends StatelessWidget {
  const RestoreScreen({super.key});

  Future<void> _confirmAdvancedRestore(BuildContext context) async {
    final state = context.read<AppState>();
    final count = state.restoreTargetCount;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Run advanced restore?'),
        content: Text(
          'Clears repair markers and installs the $count active skin(s) again. '
          'Cached archives are reused when valid, otherwise they are '
          'downloaded again. Close the game first.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Run restore'),
          ),
        ],
      ),
    );
    if (ok == true) state.advancedRestore();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final cs = context.colors;
    final text = context.text;
    final running = state.operation.running;
    final history = state.history.take(50).toList();
    final bottom = MediaQuery.viewPaddingOf(context).bottom + 16;

    return Scaffold(
      appBar: AppBar(title: const Text('Restore and history')),
      body: OperationHost(
        safeBottom: true,
        child: ListView(
          padding: EdgeInsets.fromLTRB(16, 8, 16, bottom),
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              color: cs.surfaceContainer,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Advanced restore', style: text.titleMedium),
                  const SizedBox(height: 4),
                  Text(
                    'Use this after the game repaired or reverted skins. It '
                    'clears the repair markers and installs every active skin '
                    'again. Close Mobile Legends first.',
                    style: text.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: state.restoreTargetCount == 0 || running
                        ? null
                        : () => _confirmAdvancedRestore(context),
                    child: Text(
                      state.restoreTargetCount == 0
                          ? 'No active skins'
                          : 'Restore ${state.restoreTargetCount} active',
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Material(
              color: cs.surfaceContainer,
              child: ExpansionTile(
                shape: const RoundedRectangleBorder(),
                collapsedShape: const RoundedRectangleBorder(),
                tilePadding: const EdgeInsets.symmetric(horizontal: 16),
                childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                expandedCrossAxisAlignment: CrossAxisAlignment.start,
                title: Text('Shizuku setup guide', style: text.titleSmall),
                children: [
                  for (final (i, step) in const [
                    'Install Shizuku from Google Play or GitHub.',
                    'Turn on Developer options on your phone.',
                    'Turn on Wireless debugging.',
                    'In Shizuku, choose Pairing and enter the code.',
                    'Tap Start in Shizuku.',
                    'Come back to Bang Bang and allow the permission.',
                  ].indexed)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Text(
                        '${i + 1}. $step',
                        style: text.bodyMedium
                            ?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(child: Text('History', style: text.titleMedium)),
                if (history.isNotEmpty)
                  TextButton(
                    onPressed: () => state.clearHistory(),
                    child: const Text('Clear'),
                  ),
              ],
            ),
            if (history.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  'No installs yet.',
                  style: text.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                ),
              )
            else
              for (final h in history)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(h.skinName),
                  subtitle: Text(
                    '${h.heroName} · ${formatDateTime(h.timestamp)}',
                  ),
                ),
          ],
        ),
      ),
    );
  }
}
