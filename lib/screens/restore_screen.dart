import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../util/format.dart';
import '../widgets/common.dart';
import '../widgets/operation_bar.dart';

/// Pushed from Settings: advanced restore and install history.
class RestoreScreen extends StatelessWidget {
  const RestoreScreen({super.key});

  Future<void> _confirmAdvancedRestore(BuildContext context) async {
    final state = context.read<AppState>();
    final count = state.restoreTargetCount;
    final ok = await confirm(
      context,
      title: 'Run advanced restore?',
      message: 'Clears the repair markers and installs $count active '
          '${count == 1 ? 'item' : 'items'} again. Packages already on the '
          'phone are used first.',
      action: 'Run restore',
    );
    if (ok) state.advancedRestore();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final cs = context.colors;
    final count = state.restoreTargetCount;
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
                    'Use this after the game repaired or reverted its files. '
                    'It installs every active skin and extra again.',
                    style:
                        text.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: count == 0 || running
                        ? null
                        : () => _confirmAdvancedRestore(context),
                    child: Text(
                      count == 0 ? 'Nothing active' : 'Restore $count active',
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
