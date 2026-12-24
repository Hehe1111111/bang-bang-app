import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../models/search.dart';
import '../state/app_state.dart';
import '../widgets/browse_page.dart';
import '../widgets/common.dart';
import '../widgets/poster.dart';
import 'hero_detail_screen.dart';

class HeroesScreen extends StatefulWidget {
  const HeroesScreen({super.key});

  @override
  State<HeroesScreen> createState() => _HeroesScreenState();
}

class _HeroesScreenState extends State<HeroesScreen> {
  String _query = '';
  String? _role;
  List<HeroEntry>? _indexed;
  late HeroSearch _search;
  List<String> _roles = const [];

  static Iterable<String> _rolesOf(HeroEntry hero) =>
      hero.heroInfo.role.split(RegExp(r'[\s/]+')).where((t) => t.isNotEmpty);

  void _index(List<HeroEntry> heroes) {
    if (identical(heroes, _indexed)) return;
    _indexed = heroes;
    _search = HeroSearch(heroes);
    _roles = heroes.expand(_rolesOf).toSet().toList()..sort();
  }

  static String _count(int n, String thing) =>
      '$n $thing${n == 1 ? '' : thing == 'hero' ? 'es' : 's'}';

  @override
  Widget build(BuildContext context) {
    final (heroes, active) =
        context.select((AppState s) => (s.heroes, s.activeSkins));
    _index(heroes);
    final role = _roles.contains(_role) ? _role : null;
    final searching = _query.trim().isNotEmpty;
    final found = _search.find(_query);
    final all = searching
        ? found.hits
        : [for (final hero in heroes) SearchHit(hero, null, 0)];
    final hits = role == null
        ? all
        : all.where((hit) => _rolesOf(hit.hero).contains(role)).toList();
    final skins = hits.where((hit) => hit.look != null).length;

    final note = [
      if (searching && found.close && hits.isNotEmpty) 'Closest matches',
      if (hits.isEmpty) 'No matches',
      if (hits.length > skins) _count(hits.length - skins, 'hero'),
      if (skins > 0) _count(skins, 'skin'),
      if (!searching && role == null && active.isNotEmpty)
        '${active.length} active',
    ].join(', ');

    return BrowsePage(
      title: 'Heroes',
      note: heroes.isEmpty ? '' : note,
      hint: 'Search heroes or skins',
      onSearch: (text) => setState(() => _query = text),
      tabs: ['All', ..._roles],
      tab: role == null ? 0 : _roles.indexOf(role) + 1,
      onTab: (i) => setState(() => _role = i == 0 ? null : _roles[i - 1]),
      showUpdates: true,
      empty: heroes.isEmpty,
      shown: Object.hashAll(
          [for (final hit in hits) (hit.hero.heroInfo.id, hit.look?.name)]),
      results: hits.isEmpty
          ? SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyState(
                icon: Icons.search_off_rounded,
                title: 'Nothing found',
                message: all.isEmpty
                    ? 'Try a hero, a skin or a type like Starlight.'
                    : '${_count(all.length, 'result')} in other roles.',
                actionLabel: all.isEmpty ? null : 'Show all roles',
                onAction: () => setState(() => _role = null),
              ),
            )
          : SliverLayoutBuilder(
              builder: (context, c) => SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: gridColumns(c.crossAxisExtent),
                  mainAxisSpacing: 4,
                  crossAxisSpacing: 4,
                  childAspectRatio: 0.88,
                ),
                itemCount: hits.length,
                itemBuilder: (context, i) {
                  final hero = hits[i].hero;
                  final look = hits[i].look;
                  final wearing = active[hero.heroInfo.id];
                  return look == null
                      ? _HeroTile(hero: hero, active: wearing != null)
                      : _LookTile(
                          hero: hero, look: look, active: wearing == look.name);
                },
              ),
            ),
    );
  }
}

class _HeroTile extends StatelessWidget {
  final HeroEntry hero;
  final bool active;

  const _HeroTile({required this.hero, required this.active});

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
      active: active,
      heroTag: heroTag,
      semanticsLabel: '${info.name}, $skins skins'
          '${active ? ', has an active skin' : ''}',
      onTap: () => Navigator.of(context).push(
          detailRoute(context, HeroDetailScreen(hero: hero, heroTag: heroTag))),
    );
  }
}

/// A skin found by its own name or type. Opens its hero with the skin on top.
class _LookTile extends StatelessWidget {
  final HeroEntry hero;
  final HeroLook look;
  final bool active;

  const _LookTile(
      {required this.hero, required this.look, required this.active});

  @override
  Widget build(BuildContext context) => ArtTile(
        imageUrl: look.image,
        decodeHeight: kTileDecodeHeight,
        title: look.title,
        caption: hero.heroInfo.name,
        active: active,
        semanticsLabel: '${look.title}, ${hero.heroInfo.name}'
            '${active ? ', active' : ''}',
        onTap: () => Navigator.of(context).push(detailRoute(
            context, HeroDetailScreen(hero: hero, focus: look.name))),
      );
}
