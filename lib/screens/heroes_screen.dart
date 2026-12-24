import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/poster.dart';
import '../widgets/setup_card.dart';
import 'hero_detail_screen.dart';

class HeroesScreen extends StatefulWidget {
  const HeroesScreen({super.key});

  @override
  State<HeroesScreen> createState() => _HeroesScreenState();
}

class _HeroesScreenState extends State<HeroesScreen>
    with SingleTickerProviderStateMixin {
  final _search = TextEditingController();
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 160),
    value: 1,
  );
  final _filterKey = GlobalKey();
  String _query = '';
  String? _role;
  List<HeroEntry>? _indexedHeroes;
  List<String> _roleOptions = [];
  final _searchKeys = <HeroEntry, List<String>>{};
  final _heroRoles = <HeroEntry, List<String>>{};

  @override
  void dispose() {
    _search.dispose();
    _fade.dispose();
    super.dispose();
  }

  static List<String> _roleTokens(String role) =>
      role.split(RegExp(r'[\s/]+')).where((t) => t.isNotEmpty).toList();

  void _index(List<HeroEntry> heroes) {
    if (identical(heroes, _indexedHeroes)) return;
    _indexedHeroes = heroes;
    _searchKeys.clear();
    _heroRoles.clear();
    for (final hero in heroes) {
      _heroRoles[hero] = _roleTokens(hero.heroInfo.role);
      _searchKeys[hero] = [
        hero.heroInfo.name.toLowerCase(),
        for (final skin in hero.skins) skin.name.toLowerCase(),
        for (final skin in hero.customSkins) skin.name.toLowerCase(),
      ];
    }
    _roleOptions = _heroRoles.values.expand((roles) => roles).toSet().toList()
      ..sort();
  }

  /// Search or role changed: fade the new results in, from the top.
  void _filtered(VoidCallback change) {
    setState(change);
    final scroll = PrimaryScrollController.maybeOf(context);
    final filter = _filterKey.currentContext?.findRenderObject();
    if (scroll != null && scroll.hasClients && filter is RenderSliver) {
      // Where the filters pin: the title stays away if it was scrolled away.
      final top = filter.constraints.precedingScrollExtent;
      if (scroll.offset > top) scroll.jumpTo(top);
    }
    if (!MediaQuery.disableAnimationsOf(context)) _fade.forward(from: 0.25);
  }

  Future<void> _refresh() async {
    final err = await context.read<AppState>().reloadCatalog();
    if (!mounted || err == null) return;
    showSnack(context, err);
  }

  @override
  Widget build(BuildContext context) {
    final status = context.select((AppState state) =>
        (state.heroes, state.loading, state.loadError, state.activeSkins));
    final (heroes, loading, loadError, activeSkins) = status;
    _index(heroes);
    final roles = _roleOptions;
    final role = roles.contains(_role) ? _role : null;
    final q = _query.trim().toLowerCase();
    final filtered = heroes
        .where((hero) =>
            (role == null || _heroRoles[hero]!.contains(role)) &&
            (q.isEmpty || _searchKeys[hero]!.any((name) => name.contains(q))))
        .toList();
    final activeIds = activeSkins.keys.toSet();
    final cs = context.colors;

    var count = '';
    if (heroes.isNotEmpty) {
      count = filtered.length == heroes.length
          ? '${heroes.length} heroes'
          : '${filtered.length} of ${heroes.length} heroes';
      if (activeIds.isNotEmpty) count = '$count, ${activeIds.length} active';
    }

    Widget content;
    if (loading && heroes.isEmpty) {
      content = const SliverFillRemaining(
        hasScrollBody: false,
        child: Center(child: CircularProgressIndicator()),
      );
    } else if (heroes.isEmpty) {
      content = SliverFillRemaining(
        hasScrollBody: false,
        child: EmptyState(
          icon: Icons.cloud_off_rounded,
          title: 'Could not load heroes',
          message: loadError ?? 'The catalog is empty.',
          actionLabel: 'Try again',
          onAction: _refresh,
        ),
      );
    } else if (filtered.isEmpty) {
      content = const SliverFillRemaining(
        hasScrollBody: false,
        child: EmptyState(
          icon: Icons.search_off_rounded,
          title: 'No heroes found',
          message: 'Try another name or role.',
        ),
      );
    } else {
      content = SliverLayoutBuilder(
        builder: (context, c) {
          final w = c.crossAxisExtent;
          final cols = w >= 900 ? 4 : (w >= 600 ? 3 : 2);
          return SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: cols,
              mainAxisSpacing: 4,
              crossAxisSpacing: 4,
              childAspectRatio: 0.88,
            ),
            itemCount: filtered.length,
            itemBuilder: (context, i) => _HeroCard(
              hero: filtered[i],
              active: activeIds.contains(filtered[i].heroInfo.id),
            ),
          );
        },
      );
    }

    final search = TextField(
      controller: _search,
      textInputAction: TextInputAction.search,
      onChanged: (v) => _filtered(() => _query = v),
      decoration: InputDecoration(
        hintText: 'Search heroes or skins',
        contentPadding: const EdgeInsets.symmetric(vertical: 10),
        suffixIcon: _query.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear search',
                icon: const Icon(Icons.close_rounded),
                onPressed: () {
                  _search.clear();
                  _filtered(() => _query = '');
                },
              ),
      ),
    );

    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        onRefresh: _refresh,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const FitDisplayText('Heroes', maxSize: 74, minSize: 36),
                    if (count.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text(
                          count,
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
            const SliverToBoxAdapter(
              child: SetupBanner(
                padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
              ),
            ),
            const SliverToBoxAdapter(
              child: UpdateBanner(
                padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
              ),
            ),
            SliverPersistentHeader(
              key: _filterKey,
              pinned: true,
              delegate: _FilterHeader(
                search: search,
                strip: roles.isEmpty
                    ? null
                    : UnderlineTabs(
                        labels: ['All', ...roles],
                        selected: role == null ? 0 : roles.indexOf(role) + 1,
                        onSelected: (i) => _filtered(
                            () => _role = i == 0 ? null : roles[i - 1]),
                      ),
              ),
            ),
            SliverFadeTransition(opacity: _fade, sliver: content),
            const SliverToBoxAdapter(child: SizedBox(height: 8)),
          ],
        ),
      ),
    );
  }
}

/// Search field and role strip, pinned under the status bar. A thin divider
/// shows only while content scrolls beneath it.
class _FilterHeader extends SliverPersistentHeaderDelegate {
  final Widget search;
  final Widget? strip;

  _FilterHeader({required this.search, required this.strip});

  static const _searchHeight = 56.0;
  static const _stripHeight = 48.0;

  double get _extent =>
      8 + _searchHeight + (strip == null ? 8 : _stripHeight) + 1;

  @override
  double get minExtent => _extent;

  @override
  double get maxExtent => _extent;

  @override
  Widget build(
      BuildContext context, double shrinkOffset, bool overlapsContent) {
    final cs = context.colors;
    return ColoredBox(
      color: cs.surface,
      child: Column(
        children: [
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SizedBox(height: _searchHeight, child: search),
          ),
          if (strip == null) const SizedBox(height: 8) else strip!,
          SizedBox(
            height: 1,
            child: ColoredBox(
              color: overlapsContent ? cs.outlineVariant : Colors.transparent,
            ),
          ),
        ],
      ),
    );
  }

  @override
  bool shouldRebuild(_FilterHeader old) => true;
}

class _HeroCard extends StatelessWidget {
  final HeroEntry hero;
  final bool active;

  const _HeroCard({required this.hero, required this.active});

  @override
  Widget build(BuildContext context) {
    final skins = hero.skins.length;
    final info = hero.heroInfo;
    final heroTag = 'heroes-art-${info.id}';
    return ArtTile(
      imageUrl: heroArtwork(hero),
      sourceAspect: heroArtAspect(hero),
      alignment: heroArtAlign(hero),
      decodeHeight: kTileDecodeHeight,
      title: info.name,
      tag: skins.toString().padLeft(2, '0'),
      marker: active,
      heroTag: heroTag,
      semanticsLabel: '${info.name}, $skins skins'
          '${active ? ', has an active skin' : ''}',
      onTap: () => Navigator.of(context).push(
          detailRoute(context, HeroDetailScreen(hero: hero, heroTag: heroTag))),
    );
  }
}
