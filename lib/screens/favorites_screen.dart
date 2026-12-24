import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/app_image.dart';
import '../widgets/browse_page.dart';
import '../widgets/common.dart';
import '../widgets/install_control.dart';
import '../widgets/poster.dart';
import '../widgets/setup_card.dart';
import 'hero_detail_screen.dart';

class FavoritesScreen extends StatefulWidget {
  const FavoritesScreen({super.key});

  @override
  State<FavoritesScreen> createState() => _FavoritesScreenState();
}

class _FavoritesScreenState extends State<FavoritesScreen> {
  /// Null outside select mode.
  Set<Favorite>? _selection;

  /// Brought back by Undo: these rows unfold.
  final _undone = <Favorite>{};

  void _toggle(Favorite fav, Set<Favorite> selected) {
    buzz(HapticFeedback.selectionClick);
    setState(() {
      // A hero wears one skin, so picking another one replaces it.
      _selection = selected.contains(fav)
          ? ({...selected}..remove(fav))
          : {...selected.where((f) => f.heroId != fav.heroId), fav};
    });
  }

  void _remove(Favorite fav) {
    final state = context.read<AppState>();
    final at = state.favorites.indexOf(fav);
    state.removeFavorite(fav);
    showSnack(context, 'Removed ${fav.skinName}', onUndo: () {
      _undone.add(fav);
      state.addFavorite(fav, at: at);
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final favs = context.select((AppState state) => state.favorites);
    context.select((AppState state) => state.activeSkins);
    context.select((AppState state) => state.outdatedSkins);
    final running = context.select((AppState state) => state.operation.running);
    if (favs.isEmpty) _selection = null;
    final selecting = _selection != null;
    final selected = _selection?.intersection(favs.toSet()) ?? <Favorite>{};
    final targets = selecting && selected.isEmpty
        ? const <Favorite>[]
        : state.batchFavorites(selected);
    final reinstall = targets.isNotEmpty &&
        targets.every((f) =>
            state.isActiveSkin(f.heroId, f.skinName) &&
            !state.isOutdatedSkin(f.heroId, f.skinName));
    final amount = targets.length == favs.length ? 'all' : '${targets.length}';

    return SafeArea(
      bottom: false,
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: PageTitle('Saved',
                note: favs.isEmpty
                    ? ''
                    : favs.length == 1
                        ? '1 skin'
                        : '${favs.length} skins'),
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
            const SliverToBoxAdapter(
              child: SetupBanner(padding: EdgeInsets.fromLTRB(16, 12, 16, 0)),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    PressScale(
                      enabled: !running && targets.isNotEmpty,
                      child: FilledButton.icon(
                        onPressed: running || targets.isEmpty
                            ? null
                            : () {
                                buzz(HapticFeedback.lightImpact);
                                setState(() => _selection = null);
                                state.injectAllFavorites(selected: selected);
                              },
                        icon: Icon(reinstall
                            ? Icons.refresh_rounded
                            : Icons.download_rounded),
                        label: SmoothSize(
                          alignment: Alignment.centerLeft,
                          child: Text(
                              '${reinstall ? 'Reinstall' : 'Install'} $amount'),
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: running
                          ? null
                          : () {
                              buzz(HapticFeedback.selectionClick);
                              setState(
                                  () => _selection = selecting ? null : {});
                            },
                      child: Text(selecting ? 'Done' : 'Select'),
                    ),
                  ],
                ),
              ),
            ),
            sliverCentered(
              SliverList.builder(
                itemCount: favs.length,
                itemBuilder: (context, i) {
                  final fav = favs[i];
                  return _SavedRow(
                    key: ValueKey(AppState.skinKey(fav.heroId, fav.skinName)),
                    fav: fav,
                    unfold: _undone.remove(fav),
                    selected: selecting ? selected.contains(fav) : null,
                    onSelect: running ? null : () => _toggle(fav, selected),
                    onRemove: () => _remove(fav),
                  );
                },
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 4)),
          ],
        ],
      ),
    );
  }
}

class _SavedRow extends StatefulWidget {
  final Favorite fav;

  /// Opens up when it first shows.
  final bool unfold;

  /// Null outside select mode.
  final bool? selected;
  final VoidCallback? onSelect;
  final VoidCallback onRemove;

  const _SavedRow({
    super.key,
    required this.fav,
    required this.unfold,
    required this.selected,
    required this.onSelect,
    required this.onRemove,
  });

  @override
  State<_SavedRow> createState() => _SavedRowState();
}

class _SavedRowState extends State<_SavedRow>
    with SingleTickerProviderStateMixin {
  static const _imageWidth = 96.0;

  bool _first = true;

  /// Folds the row away before it leaves the list.
  late final _shown = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
    value: 1,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_first && widget.unfold && !MediaQuery.disableAnimationsOf(context)) {
      _shown.forward(from: 0);
    }
    _first = false;
  }

  @override
  void dispose() {
    _shown.dispose();
    super.dispose();
  }

  Future<void> _remove() async {
    if (!MediaQuery.disableAnimationsOf(context)) await _shown.reverse();
    if (mounted) widget.onRemove();
  }

  void _open() {
    final fav = widget.fav;
    final hero = context
        .read<AppState>()
        .heroes
        .where((hero) => hero.heroInfo.id == fav.heroId)
        .firstOrNull;
    if (hero == null) return;
    Navigator.of(context).push(detailRoute(
        context, HeroDetailScreen(hero: hero, focus: fav.skinName)));
  }

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final fav = widget.fav;
    final operation = context.select((AppState s) =>
        s.operationFor(AppState.skinKey(fav.heroId, fav.skinName)));
    final active = context
        .select((AppState s) => s.isActiveSkin(fav.heroId, fav.skinName));
    final outdated = context
        .select((AppState s) => s.isOutdatedSkin(fav.heroId, fav.skinName));
    final pkg = context.select((AppState s) => s.packageFor(fav.skinSc));
    final selected = widget.selected;
    final progress = operation.progress;

    final content = Row(
      children: [
        const SizedBox(width: _imageWidth + 12),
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
                  progress?.detail ?? fav.heroName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodySmall?.copyWith(
                      color: progress == null
                          ? context.onPanelMuted
                          : context.onPanel),
                ),
                const SizedBox(height: 8),
                InstallControl(
                  active: active,
                  outdated: outdated,
                  unavailable:
                      fav.skinSc.isEmpty || (pkg != null && !pkg.available),
                  enabled: !operation.running,
                  progress: progress,
                  finished: operation.finished,
                  onInstall: () => state.injectSkin(fav),
                  onRestore: () => state.restoreSkin(fav.heroId, fav.skinName),
                ),
              ],
            ),
          ),
        ),
        SizedBox(
          width: 56,
          child: PopSwitcher(
            child: selected == null
                ? IconButton(
                    key: const ValueKey('remove'),
                    tooltip: 'Remove from Saved',
                    color: context.onPanel,
                    icon: const Icon(Icons.delete_outline_rounded),
                    onPressed: _remove,
                  )
                : Checkbox(
                    key: const ValueKey('check'),
                    value: selected,
                    // On the ink panel in both themes.
                    activeColor: kAccent,
                    checkColor: kInk,
                    side: const BorderSide(color: kPaper, width: 2),
                    onChanged: widget.onSelect == null
                        ? null
                        : (_) => widget.onSelect!(),
                    semanticLabel: 'Select ${fav.skinName}',
                  ),
          ),
        ),
      ],
    );

    return SizeTransition(
      sizeFactor: CurvedAnimation(parent: _shown, curve: Curves.easeInOutCubic),
      alignment: Alignment.topCenter,
      child: FadeTransition(
        opacity: _shown,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: AnimatedContainer(
            duration: context.motion(150),
            color: selected == true ? const Color(0xFF332F28) : context.panel,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                onTap: selected == null ? _open : widget.onSelect,
                onLongPress: widget.onSelect,
                child: Stack(
                  children: [
                    Positioned(
                      left: 0,
                      top: 0,
                      bottom: 0,
                      width: _imageWidth,
                      child: AppImage(
                        url: fav.skinImage,
                        preferThumbnail: true,
                        alignment: kArtAlign,
                      ),
                    ),
                    Positioned(
                        left: 8, top: 8, child: ActiveMark(active: active)),
                    content,
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
