import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/poster.dart';

class CosmeticsScreen extends StatefulWidget {
  const CosmeticsScreen({super.key});

  @override
  State<CosmeticsScreen> createState() => _CosmeticsScreenState();
}

class _CosmeticsScreenState extends State<CosmeticsScreen> {
  static final _categories = CosmeticCategory.values
      .where((category) => category != CosmeticCategory.newlyAdded)
      .toList(growable: false);
  CosmeticCategory _category = _categories.first;

  Future<void> _refresh() async {
    final err = await context.read<AppState>().reloadCatalog();
    if (!mounted || err == null) return;
    showSnack(context, err);
  }

  @override
  Widget build(BuildContext context) {
    final (items, loading, error) = context.select((AppState s) =>
        (s.cosmetics(_category), s.loading && s.catalog == null, s.loadError));

    Widget content;
    if (loading) {
      content = const SliverFillRemaining(
        hasScrollBody: false,
        child: Center(child: CircularProgressIndicator()),
      );
    } else if (items.isEmpty) {
      content = SliverFillRemaining(
        hasScrollBody: false,
        child: EmptyState(
          icon: Icons.auto_awesome_outlined,
          title: error != null ? 'Could not load extras' : 'Nothing here yet',
          message: error ?? '',
          actionLabel: error != null ? 'Try again' : null,
          onAction: error != null ? _refresh : null,
        ),
      );
    } else {
      content = SliverLayoutBuilder(
        builder: (context, c) {
          final w = c.crossAxisExtent;
          final cols = w >= 900 ? 4 : (w >= 600 ? 3 : 2);
          final cell = (w - (cols - 1) * 4) / cols;
          return SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: cols,
              mainAxisSpacing: 4,
              crossAxisSpacing: 4,
              mainAxisExtent: cell * 1.1 + 56,
            ),
            itemCount: items.length,
            itemBuilder: (context, i) =>
                _CosmeticTile(category: _category, item: items[i]),
          );
        },
      );
    }

    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        onRefresh: _refresh,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(16, 20, 16, 8),
                child: FitDisplayText('Extras', maxSize: 74, minSize: 36),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: UnderlineTabs(
                  labels: [for (final c in _categories) c.label],
                  selected: _categories.indexOf(_category),
                  onSelected: (i) => setState(() => _category = _categories[i]),
                ),
              ),
            ),
            content,
            const SliverToBoxAdapter(child: SizedBox(height: 8)),
          ],
        ),
      ),
    );
  }
}

class _CosmeticTile extends StatelessWidget {
  final CosmeticCategory category;
  final CosmeticItem item;

  const _CosmeticTile({required this.category, required this.item});

  Future<void> _confirmRemove(BuildContext context, AppState state) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove this item?'),
        content: Text(
            'This puts back the files ${item.title} replaced in Bang Bang.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok == true) state.restoreCosmetic(category, item);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final injected = context
        .select((AppState s) => s.isCosmeticInjected(category, item.title));
    final pkg = context.select((AppState s) => s.packageFor(item.sc));
    final unavailable = item.sc.isEmpty || (pkg != null && !pkg.available);
    final running = context.select((AppState s) => s.operation.running);

    final Widget action;
    if (injected) {
      action = Row(
        children: [
          const Expanded(
            child: PanelButton(
              label: 'Active',
              icon: Icons.check_rounded,
              quiet: true,
              onPressed: null,
            ),
          ),
          IconButton(
            tooltip: 'Remove',
            onPressed: () => _confirmRemove(context, state),
            style: IconButton.styleFrom(foregroundColor: kPaper),
            icon: const Icon(Icons.undo_rounded),
          ),
        ],
      );
    } else if (unavailable) {
      action = const PanelButton(label: 'Unavailable', onPressed: null);
    } else {
      action = PanelButton(
        label: 'Install',
        onPressed: running ? null : () => state.injectCosmetic(category, item),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ArtTile(
            imageUrl: item.img,
            title: item.title,
            sourceAspect: 1,
          ),
        ),
        Container(
          height: 56,
          color: context.panel,
          padding: const EdgeInsets.all(4),
          child: SizedBox(width: double.infinity, height: 48, child: action),
        ),
      ],
    );
  }
}
