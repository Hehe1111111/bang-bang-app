import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/app_image.dart';
import '../widgets/common.dart';
import '../widgets/poster.dart';

class FavoritesScreen extends StatelessWidget {
  const FavoritesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final favs = state.favorites;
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
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton.icon(
                    onPressed: state.operation.running
                        ? null
                        : () => state.injectAllFavorites(),
                    icon: const Icon(Icons.download_rounded),
                    label: const Text('Install all'),
                  ),
                ),
              ),
            ),
            sliverCentered(
              SliverList.separated(
                itemCount: favs.length,
                separatorBuilder: (_, __) => const SizedBox(height: 4),
                itemBuilder: (context, i) => _FavoriteRow(fav: favs[i]),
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

  const _FavoriteRow({required this.fav});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final text = context.text;
    final op = state.operation;
    final active = state.isActiveSkin(fav.heroId, fav.skinName);
    final busy = op.running && op.activeKey == '${fav.heroId}:${fav.skinName}';
    final pkg = fav.skinSc.isEmpty ? null : state.packageFor(fav.skinSc);
    final unavailable =
        fav.skinSc.isEmpty || (pkg != null && !pkg.available);

    final Widget action;
    if (busy) {
      action = SizedBox(
        width: 88,
        child: LinearProgressIndicator(
          value: op.overallFraction,
          color: kAccent,
          backgroundColor: const Color(0xFF3A362D),
        ),
      );
    } else if (active) {
      action = const PanelButton(
        label: 'Active',
        icon: Icons.check_rounded,
        quiet: true,
        onPressed: null,
      );
    } else if (unavailable) {
      action = const PanelButton(label: 'Unavailable', onPressed: null);
    } else {
      action = PanelButton(
        label: 'Install',
        onPressed: op.running ? null : () => state.injectSkinFromFavorite(fav),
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
                    style: text.bodySmall?.copyWith(color: context.onPanelMuted),
                  ),
                  const SizedBox(height: 8),
                  action,
                ],
              ),
            ),
          ),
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
