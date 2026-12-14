import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/catalog_api.dart';
import '../services/engine_service.dart';
import '../state/app_state.dart';
import '../state/theme_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/poster.dart';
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
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
        children: [
          const FitDisplayText('Settings', maxSize: 74, minSize: 36),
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
                      : '${catalog.source.label} · '
                          'updated ${formatDate(catalog.generated.toLocal())}',
                ),
              ),
              if (catalog != null)
                ListTile(
                  title: const Text('Packages'),
                  subtitle: Text('${catalog.packages.length} ready to install'),
                ),
              ListTile(
                title: const Text('Skin list address'),
                subtitle: Text(state.listSource),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: state.syncing ? null : () => _editSource(context, state),
              ),
              ListTile(
                title: Text(
                    'Downloaded packages, ${formatBytes(state.cacheBytes)}'),
                trailing: TextButton(
                  onPressed: state.cacheBytes == 0 || state.operation.running
                      ? null
                      : () => _clearCache(context, state),
                  child: const Text('Clear'),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed:
                        state.syncing ? null : () => _sync(context, state),
                    icon: state.syncing
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.sync_rounded),
                    label: Text(state.syncing ? 'Syncing' : 'Sync catalog'),
                  ),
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
                    ButtonSegment(value: ThemeMode.system, label: Text('System')),
                    ButtonSegment(value: ThemeMode.light, label: Text('Light')),
                    ButtonSegment(value: ThemeMode.dark, label: Text('Dark')),
                  ],
                  selected: {theme.mode},
                  onSelectionChanged: (s) => theme.setMode(s.first),
                ),
              ),
            ],
          ),
          _Group(
            title: 'Restore and history',
            children: [
              ListTile(
                title: const Text('Restore and history'),
                subtitle: Text(
                  '${state.restoreTargetCount} active · '
                  '${state.history.length} in history',
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const RestoreScreen(),
                  ),
                ),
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 28),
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
    );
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
      leading: Icon(
        ok ? Icons.check_circle_rounded : Icons.error_outline_rounded,
        color: ok ? cs.onSurface : context.warning,
      ),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: actionLabel == null
          ? null
          : TextButton(onPressed: onAction, child: Text(actionLabel!)),
    );
  }
}
