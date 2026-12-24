import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../models/search.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/browse_page.dart';
import '../widgets/common.dart';
import '../widgets/install_control.dart';
import '../widgets/poster.dart';

class CosmeticsScreen extends StatefulWidget {
  const CosmeticsScreen({super.key});

  @override
  State<CosmeticsScreen> createState() => _CosmeticsScreenState();
}

class _CosmeticsScreenState extends State<CosmeticsScreen> {
  CosmeticCategory _category = CosmeticCategory.values.first;
  String _query = '';

  /// Leaves out the old "Restore" packages: they write game files from 2021.
  /// Restore puts back what this phone had. One in use can still be undone.
  static List<CosmeticItem> _offered(AppState state, CosmeticCategory c) => [
        for (final item in state.cosmetics(c))
          if (item.title != 'Restore' ||
              state.isCosmeticInjected(c, item.title))
            item
      ];

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    context.select((AppState s) => s.catalog);
    context.select((AppState s) => s.injectedCosmetics);

    List<CosmeticItem> find(CosmeticCategory c) =>
        searchTitles(_offered(state, c), (item) => item.title, _query);
    final items = find(_category);
    final other = items.isNotEmpty
        ? null
        : CosmeticCategory.values.where((c) => find(c).isNotEmpty).firstOrNull;
    final label = _category.label.toLowerCase();

    return BrowsePage(
      title: 'Extras',
      note: state.catalog == null
          ? ''
          : switch (items.length) {
              0 => 'No matches',
              1 => '1 ${label.substring(0, label.length - 1)}',
              final n => '$n $label',
            },
      hint: 'Search extras',
      onSearch: (text) => setState(() => _query = text),
      tabs: [for (final c in CosmeticCategory.values) c.label],
      tab: _category.index,
      onTab: (i) => setState(() => _category = CosmeticCategory.values[i]),
      empty: state.catalog == null,
      shown: Object.hashAll([for (final item in items) item.title]),
      results: items.isEmpty
          ? SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyState(
                icon: Icons.search_off_rounded,
                title: 'No $label found',
                message: other == null
                    ? 'Try another name.'
                    : 'There are matches in ${other.label}.',
                actionLabel: other == null ? null : 'Show ${other.label}',
                onAction: () => setState(() => _category = other!),
              ),
            )
          : SliverLayoutBuilder(
              builder: (context, c) {
                final cols = gridColumns(c.crossAxisExtent);
                final cell = (c.crossAxisExtent - (cols - 1) * 4) / cols;
                return SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cols,
                    mainAxisSpacing: 4,
                    crossAxisSpacing: 4,
                    mainAxisExtent: cell * 1.1 + 56,
                  ),
                  itemCount: items.length,
                  itemBuilder: (context, i) => _CosmeticTile(
                    key: ValueKey(
                        AppState.cosmeticKey(_category, items[i].title)),
                    category: _category,
                    item: items[i],
                  ),
                );
              },
            ),
    );
  }
}

class _CosmeticTile extends StatelessWidget {
  final CosmeticCategory category;
  final CosmeticItem item;

  const _CosmeticTile({super.key, required this.category, required this.item});

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final active = context
        .select((AppState s) => s.isCosmeticInjected(category, item.title));
    final pkg = context.select((AppState s) => s.packageFor(item.sc));
    final operation = context.select((AppState s) =>
        s.operationFor(AppState.cosmeticKey(category, item.title)));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ArtTile(
            imageUrl: item.img,
            title: item.title,
            sourceAspect: 1,
            active: active,
          ),
        ),
        Container(
          height: 56,
          color: context.panel,
          padding: const EdgeInsets.all(4),
          child: InstallControl(
            active: active,
            unavailable: item.sc.isEmpty || (pkg != null && !pkg.available),
            enabled: !operation.running,
            progress: operation.progress,
            finished: operation.finished,
            onInstall: () => state.injectCosmetic(category, item),
            onRestore: () => state.restoreCosmetic(category, item),
          ),
        ),
      ],
    );
  }
}
