import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/app_image.dart';
import '../widgets/common.dart';
import '../widgets/poster.dart';

class FavoritesScreen extends StatefulWidget {
  const FavoritesScreen({super.key});

  @override
  State<FavoritesScreen> createState() => _FavoritesScreenState();
}

class _FavoritesScreenState extends State<FavoritesScreen> {
  Set<Favorite>? _selection;

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final favs = context.select((AppState state) => state.favorites);
    context.select((AppState state) => state.activeSkins);
    context.select((AppState state) => state.outdatedSkins);
    final running = context.select((AppState state) => state.operation.running);
    final selected = _selection?.intersection(favs.toSet()) ?? <Favorite>{};
    final targets = state.batchFavorites(selected);
    final reinstall = targets.isNotEmpty &&
        targets.every((f) =>
            state.isActiveSkin(f.heroId, f.skinName) &&
            !state.isOutdatedSkin(f.heroId, f.skinName));
    final cs = context.colors;

    return SafeArea(
      bottom: false,
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const FitDisplayText('Saved', maxSize: 74, minSize: 36),
                  if (favs.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(
                        favs.length == 1 ? '1 skin' : '${favs.length} skins',
                        style: context.text.bodyMedium?.copyWith(
                          color: cs.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (favs.isEmpty)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyState(
                icon: Icons.favorite_border_rounded,
                title: 'Nothing saved yet',
                message: 'Tap the heart on a skin to keep it here.',
              ),
            )
          else ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                child: Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilledButton.icon(
                      onPressed: running
                          ? null
                          : () => state.injectAllFavorites(selected: selected),
                      icon: const Icon(Icons.download_rounded),
                      label: Text(reinstall ? 'Reinstall all' : 'Install all'),
                    ),
                    TextButton(
                      onPressed: running
                          ? null
                          : () => setState(() {
                                _selection = _selection == null ? {} : null;
                              }),
                      child: Text(_selection == null ? 'Select' : 'Done'),
                    ),
                    if (selected.isNotEmpty)
                      Text('${selected.length} selected'),
                  ],
                ),
              ),
            ),
            sliverCentered(
              SliverList.separated(
                itemCount: favs.length,
                separatorBuilder: (_, __) => const SizedBox(height: 4),
                itemBuilder: (context, i) {
                  final fav = favs[i];
                  return _FavoriteRow(
                    fav: fav,
                    selected:
                        _selection == null ? null : selected.contains(fav),
                    onSelect: () => setState(() {
                      _selection = {...selected};
                      if (!_selection!.remove(fav)) _selection!.add(fav);
                    }),
                  );
                },
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 8)),
          ],
        ],
      ),
    );
  }
}

class _FavoriteRow extends StatelessWidget {
  final Favorite fav;

  final bool? selected;
  final VoidCallback onSelect;

  const _FavoriteRow(
      {required this.fav, this.selected, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final text = context.text;
    final operation = context
        .select((AppState s) => s.skinOperation(fav.heroId, fav.skinName));
    final active = context
        .select((AppState s) => s.isActiveSkin(fav.heroId, fav.skinName));
    final outdated = context
        .select((AppState s) => s.isOutdatedSkin(fav.heroId, fav.skinName));
    final op = operation.progress;
    final pkg = context.select((AppState s) => s.packageFor(fav.skinSc));
    final unavailable = fav.skinSc.isEmpty || (pkg != null && !pkg.available);

    final Widget action;
    if (op != null) {
      action = SizedBox(
        width: 88,
        child: LinearProgressIndicator(
          value: op.overallFraction,
          color: kAccent,
          backgroundColor: const Color(0xFF3A362D),
        ),
      );
    } else if (active) {
      action = Wrap(
        spacing: 4,
        children: [
          PanelButton(
            label: outdated ? 'Update' : 'Reinstall',
            icon: outdated ? Icons.update_rounded : Icons.check_rounded,
            quiet: !outdated,
            onPressed: operation.running
                ? null
                : () => state.injectSkinFromFavorite(fav),
          ),
          PanelButton(
            label: 'Restore',
            quiet: true,
            onPressed: operation.running
                ? null
                : () => state.restoreSkin(fav.heroId, fav.skinName),
          ),
        ],
      );
    } else if (unavailable) {
      action = const PanelButton(label: 'Unavailable', onPressed: null);
    } else {
      action = PanelButton(
        label: 'Install',
        onPressed:
            operation.running ? null : () => state.injectSkinFromFavorite(fav),
      );
    }

    return Material(
      color: context.panel,
      child: Row(
        children: [
          SizedBox(
            width: 96,
            height: 96,
            child: AppImage(
              url: fav.skinImage,
              preferThumbnail: true,
              alignment: kArtAlign,
              sourceAspect: 16 / 9,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FitDisplayText(
                    fav.skinName,
                    maxSize: 22,
                    minSize: 13,
                    width: 70,
                    height: 1.0,
                    color: context.onPanel,
                  ),
                  Text(
                    fav.heroName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style:
                        text.bodySmall?.copyWith(color: context.onPanelMuted),
                  ),
                  const SizedBox(height: 8),
                  action,
                ],
              ),
            ),
          ),
          if (selected != null)
            Checkbox(
              value: selected,
              onChanged: operation.running ? null : (_) => onSelect(),
              semanticLabel: 'Select ${fav.skinName}',
            )
          else
            IconButton(
              tooltip: 'Remove from Saved',
              style: IconButton.styleFrom(foregroundColor: kPaper),
              icon: const Icon(Icons.delete_outline_rounded),
              onPressed: () => state.removeFavorite(fav.heroId, fav.skinName),
            ),
        ],
      ),
    );
  }
}
