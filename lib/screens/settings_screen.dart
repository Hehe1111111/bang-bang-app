import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../api/catalog_api.dart';
import '../services/engine_service.dart';
import '../state/app_state.dart';
import '../state/theme_controller.dart';
import '../theme/app_theme.dart';
import '../util/format.dart';
import '../widgets/browse_page.dart';
import '../widgets/common.dart';
import '../widgets/setup_card.dart';
import 'restore_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  Future<void> _sync(BuildContext context, AppState state) async {
    final err = await state.reloadCatalog();
    if (!context.mounted) return;
    showSnack(context, err ?? 'Catalog updated');
  }

  Future<void> _editSource(BuildContext context, AppState state) async {
    final value = await showDialog<String>(
      context: context,
      builder: (_) => _SourceDialog(current: state.listSource),
    );
    if (value == null || value == state.listSource || !context.mounted) return;
    final err = await state.setListSource(value);
    if (!context.mounted) return;
    showSnack(context, err ?? 'Skin list address saved');
  }

  Future<void> _clearCache(BuildContext context, AppState state) async {
    await state.clearPackageCache();
    if (!context.mounted) return;
    showSnack(context, 'Downloaded packages cleared');
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final theme = context.watch<ThemeController>();
    final cs = context.colors;
    final text = context.text;
    final game = state.game;
    final catalog = state.catalog;
    final shizuku = shizukuAction(state);
    final shizukuText = [
      shizukuLabel(state),
      if (state.shizukuDetail.isNotEmpty &&
          state.shizukuDetail != shizukuLabel(state))
        state.shizukuDetail,
    ].join('\n');

    return SafeArea(
      bottom: false,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 16),
        children: [
          const PageTitle('Settings'),
          _Group(
            title: 'Setup status',
            children: [
              _StatusTile(
                ok: game != null,
                title: 'Game',
                subtitle: game == null ? 'Not found' : game.packageName,
                actionLabel: game == null ? 'Check again' : null,
                onAction: () => state.refreshEnv(),
              ),
              _StatusTile(
                ok: state.storageGranted,
                title: 'Storage access',
                subtitle: state.storageGranted ? 'Allowed' : 'Not allowed',
                actionLabel: state.storageGranted ? null : 'Allow',
                onAction: () => state.grantStorage(),
              ),
              _StatusTile(
                ok: state.shizukuReady,
                title: 'Shizuku',
                subtitle: shizukuText,
                actionLabel: shizuku?.label,
                onAction: () => shizuku?.run(),
              ),
              if (!state.shizukuReady) const _ShizukuGuide(),
            ],
          ),
          _Group(
            title: 'Library',
            children: [
              ListTile(
                title: const Text('Catalog'),
                subtitle: Text(
                  catalog == null
                      ? 'Not loaded'
                      : '${catalog.packages.length} packages, '
                          'updated ${formatDate(catalog.generated.toLocal())}',
                ),
                trailing: _SyncButton(
                  syncing: state.syncing,
                  onPressed: () => _sync(context, state),
                ),
              ),
              ListTile(
                title: const Text('Skin list address'),
                subtitle: Text(state.listSource),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: state.syncing ? null : () => _editSource(context, state),
              ),
              ListTile(
                title: const Text('Downloaded packages'),
                subtitle: Text(state.cacheBytes == 0
                    ? 'None'
                    : formatBytes(state.cacheBytes)),
                trailing: TextButton(
                  onPressed: state.cacheBytes == 0 || state.operation.running
                      ? null
                      : () => _clearCache(context, state),
                  child: const Text('Clear'),
                ),
              ),
            ],
          ),
          _Group(
            title: 'Appearance',
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: SegmentedButton<ThemeMode>(
                  expandedInsets: EdgeInsets.zero,
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                        value: ThemeMode.system, label: Text('System')),
                    ButtonSegment(value: ThemeMode.light, label: Text('Light')),
                    ButtonSegment(value: ThemeMode.dark, label: Text('Dark')),
                  ],
                  selected: {theme.mode},
                  onSelectionChanged: (s) {
                    buzz(HapticFeedback.selectionClick);
                    theme.setMode(s.first);
                  },
                ),
              ),
            ],
          ),
          _Group(
            title: 'Repair',
            children: [
              ListTile(
                title: const Text('Restore and history'),
                subtitle: Text(
                  '${state.restoreTargetCount} active · '
                  '${state.history.length} in history',
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context)
                    .push(detailRoute(context, const RestoreScreen())),
              ),
            ],
          ),
          _Group(
            title: 'About',
            children: [
              ListTile(
                title: FutureBuilder<String>(
                  future: EngineService.appVersion(),
                  builder: (_, v) => Text('Bang Bang ${v.data ?? ''}'.trim()),
                ),
                subtitle: Text(
                  'Mobile Legends is closed before any file changes.',
                  style: text.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SourceDialog extends StatefulWidget {
  final String current;

  const _SourceDialog({required this.current});

  @override
  State<_SourceDialog> createState() => _SourceDialogState();
}

class _SourceDialogState extends State<_SourceDialog> {
  late final _text = TextEditingController(text: widget.current);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Skin list address'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Only change this if the list has moved. '
              'Use owner/name from GitHub or an https link.'),
          const SizedBox(height: 16),
          TextField(
            controller: _text,
            autocorrect: false,
            keyboardType: TextInputType.url,
            onSubmitted: (v) => Navigator.pop(context, v),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, CatalogApi.defaultSource),
          child: const Text('Use default'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _text.text),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class _Group extends StatelessWidget {
  final String title;
  final List<Widget> children;

  const _Group({required this.title, required this.children});

  @override
  Widget build(BuildContext context) {
    return Padding(
        padding: const EdgeInsets.fromLTRB(16, 28, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: context.colors.onSurface, width: 3),
                ),
              ),
              padding: const EdgeInsets.only(top: 10, bottom: 4),
              child: Text(title, style: context.text.titleMedium),
            ),
            ...children,
          ],
        ));
  }
}

class _StatusTile extends StatelessWidget {
  final bool ok;
  final String title;
  final String subtitle;
  final String? actionLabel;
  final VoidCallback onAction;

  const _StatusTile({
    required this.ok,
    required this.title,
    required this.subtitle,
    required this.onAction,
    this.actionLabel,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.colors;
    return ListTile(
      leading: PopSwitcher(
        child: Icon(
          ok ? Icons.check_circle_rounded : Icons.error_outline_rounded,
          key: ValueKey(ok),
          color: ok ? cs.onSurface : context.warning,
        ),
      ),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: actionLabel == null
          ? null
          : TextButton(onPressed: onAction, child: Text(actionLabel!)),
    );
  }
}

/// Turns while the catalog syncs, and finishes its turn when that ends.
class _SyncButton extends StatefulWidget {
  final bool syncing;
  final VoidCallback onPressed;

  const _SyncButton({required this.syncing, required this.onPressed});

  @override
  State<_SyncButton> createState() => _SyncButtonState();
}

class _SyncButtonState extends State<_SyncButton>
    with SingleTickerProviderStateMixin {
  late final _turn = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _update();
  }

  @override
  void didUpdateWidget(_SyncButton old) {
    super.didUpdateWidget(old);
    if (old.syncing != widget.syncing) _update();
  }

  void _update() {
    if (widget.syncing && !MediaQuery.disableAnimationsOf(context)) {
      _turn.repeat();
    } else if (_turn.isAnimating) {
      _turn.forward();
    }
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: widget.syncing ? 'Syncing' : 'Sync catalog',
        color: context.colors.onSurface,
        // In line with the icons of the rows below.
        padding: EdgeInsets.zero,
        alignment: Alignment.centerRight,
        onPressed: widget.syncing ? null : widget.onPressed,
        icon: RotationTransition(
          // Counter-clockwise, the way the arrows point.
          turns: ReverseAnimation(_turn),
          child: const Icon(Icons.sync_rounded),
        ),
      );
}

class _ShizukuGuide extends StatelessWidget {
  const _ShizukuGuide();

  static const _steps = [
    'Install Shizuku from Google Play or GitHub.',
    'Turn on Developer options on your phone.',
    'Turn on Wireless debugging.',
    'In Shizuku, choose Pairing and enter the code.',
    'Tap Start in Shizuku.',
    'Come back to Bang Bang and allow the permission.',
  ];

  @override
  Widget build(BuildContext context) => ExpansionTile(
        shape: const RoundedRectangleBorder(),
        collapsedShape: const RoundedRectangleBorder(),
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(bottom: 12),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        title: const Text('Shizuku setup guide'),
        children: [
          for (final (i, step) in _steps.indexed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                '${i + 1}. $step',
                style: context.text.bodyMedium
                    ?.copyWith(color: context.colors.onSurfaceVariant),
              ),
            ),
        ],
      );
}
