import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/app_image.dart';
import '../widgets/artwork_card.dart';
import '../widgets/common.dart';
import '../widgets/operation_bar.dart';
import '../widgets/poster.dart';
import '../widgets/setup_card.dart';

class HeroDetailScreen extends StatefulWidget {
  final HeroEntry hero;

  /// Shared element tag of the tile this page opened from, when that tile
  /// showed the same art.
  final Object? heroTag;

  /// Name of the look this page was opened for. It is listed first.
  final String? focus;

  const HeroDetailScreen(
      {super.key, required this.hero, this.heroTag, this.focus});

  @override
  State<HeroDetailScreen> createState() => _HeroDetailScreenState();
}

class _HeroDetailScreenState extends State<HeroDetailScreen> {
  static const _barHeight = 64.0;

  late final _looks = widget.hero.looks;
  late final _kinds = [
    for (final kind in LookKind.values)
      if (kind == LookKind.skin || _looks.any((look) => look.kind == kind)) kind
  ];

  /// First in its list: what was asked for, else what the hero wears. Decided
  /// once, so installing never moves the rows.
  late final String? _first = widget.focus ??
      context.read<AppState>().activeSkins[widget.hero.heroInfo.id];
  late int _tab = _startTab();

  int _startTab() {
    for (final look in _looks) {
      if (look.name == widget.focus) return _kinds.indexOf(look.kind);
    }
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    final hero = widget.hero;
    final info = hero.heroInfo;
    final bottom = MediaQuery.viewPaddingOf(context).bottom + 16;
    final top = MediaQuery.paddingOf(context).top;
    final width = MediaQuery.sizeOf(context).width;
    final expanded = (width * 0.85).clamp(260.0, 460.0).toDouble();
    final meta = [
      info.role,
      info.lane,
      '${hero.skins.length} skins',
      if (hero.customSkins.isNotEmpty) '${hero.customSkins.length} custom',
    ].where((e) => e.isNotEmpty).toList();
    final cs = context.colors;

    return Scaffold(
      body: OperationHost(
        safeBottom: true,
        child: FlickTabs(
          count: _kinds.length + 1,
          selected: _tab,
          onSelected: (i) => setState(() => _tab = i),
          child: CustomScrollView(
            // Pulling down stretches the art.
            physics: const BouncingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics()),
            slivers: [
              SliverAppBar(
                pinned: true,
                stretch: true,
                automaticallyImplyLeading: false,
                toolbarHeight: _barHeight,
                expandedHeight: expanded,
                backgroundColor: kInk,
                surfaceTintColor: Colors.transparent,
                elevation: 0,
                scrolledUnderElevation: 0,
                // The top is always dark (scrim or ink bar): light icons.
                systemOverlayStyle: const SystemUiOverlayStyle(
                  statusBarColor: Colors.transparent,
                  statusBarIconBrightness: Brightness.light,
                  statusBarBrightness: Brightness.dark,
                ),
                leadingWidth: 64,
                leading: Align(
                  alignment: Alignment.centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 16),
                    child: IconButton(
                      tooltip: 'Back',
                      onPressed: () => Navigator.of(context).maybePop(),
                      style: IconButton.styleFrom(
                        fixedSize: const Size(48, 48),
                        backgroundColor: kInk,
                        foregroundColor: kPaper,
                      ),
                      icon: const Icon(Icons.arrow_back_rounded),
                    ),
                  ),
                ),
                flexibleSpace: _DetailHeader(
                  hero: hero,
                  heroTag: widget.heroTag,
                  top: top,
                  expanded: expanded,
                  barHeight: _barHeight,
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: 16,
                        runSpacing: 4,
                        children: [
                          for (final m in meta)
                            Text(
                              m,
                              style: context.text.bodyMedium?.copyWith(
                                color: cs.onSurface,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                        ],
                      ),
                      const SetupBanner(padding: EdgeInsets.only(top: 12)),
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 8),
                  child: UnderlineTabs(
                    labels: [for (final kind in _kinds) kind.label, 'About'],
                    selected: _tab,
                    onSelected: (i) => setState(() => _tab = i),
                  ),
                ),
              ),
              FadeOnChange(
                sliver: true,
                value: _tab,
                index: _tab,
                child: _tab < _kinds.length
                    ? _LooksTab(
                        hero: hero,
                        looks: [
                          for (final look in _looks)
                            if (look.kind == _kinds[_tab]) look
                        ],
                        first: _first,
                      )
                    : _AboutTab(hero: hero),
              ),
              SliverToBoxAdapter(child: SizedBox(height: bottom)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Art with a gentle parallax that melts into a compact ink bar holding the
/// hero name. The back button lives in the app bar itself.
class _DetailHeader extends StatelessWidget {
  final HeroEntry hero;
  final Object? heroTag;
  final double top;
  final double expanded;
  final double barHeight;

  const _DetailHeader({
    required this.hero,
    required this.heroTag,
    required this.top,
    required this.expanded,
    required this.barHeight,
  });

  @override
  Widget build(BuildContext context) {
    final name = hero.heroInfo.name;
    final url = heroArtwork(hero);
    final aspect = heroArtAspect(hero);
    final animate = !MediaQuery.disableAnimationsOf(context);
    final maxExtent = top + expanded;
    final minExtent = top + barHeight;

    return LayoutBuilder(
      builder: (context, c) {
        final t = ((c.maxHeight - minExtent) / (maxExtent - minExtent))
            .clamp(0.0, 1.0)
            .toDouble();
        final scrolled =
            (maxExtent - c.maxHeight).clamp(0.0, maxExtent).toDouble();
        final artHeight = math.max(maxExtent, c.maxHeight);
        final inkAlpha = (1 - t / 0.4).clamp(0.0, 1.0).toDouble();
        final bigName = ((t - 0.3) / 0.4).clamp(0.0, 1.0).toDouble();
        final barName = ((0.25 - t) / 0.2).clamp(0.0, 1.0).toDouble();

        Widget image = AppImage(
          url: url,
          alignment: heroArtAlign(hero),
          sourceAspect: aspect,
          label: name,
          decodeHeight: maxExtent,
          previewHeight: kTileDecodeHeight,
        );
        if (heroTag case final tag? when animate) {
          image = Hero(
            tag: tag,
            // Tile-sized decode in flight, so the image never reloads.
            flightShuttleBuilder: (_, __, ___, ____, _____) => AppImage(
              url: url,
              alignment: heroArtAlign(hero),
              sourceAspect: aspect,
              decodeHeight: kTileDecodeHeight,
            ),
            child: image,
          );
        }

        return Stack(
          fit: StackFit.expand,
          children: [
            Positioned(
              left: 0,
              right: 0,
              top: -scrolled * 0.3,
              height: artHeight,
              child: image,
            ),
            const Positioned.fill(child: Scrim()),
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              height: minExtent,
              child: const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x99000000), Color(0x00000000)],
                  ),
                ),
              ),
            ),
            if (inkAlpha > 0)
              Positioned.fill(
                child: ColoredBox(color: kInk.withValues(alpha: inkAlpha)),
              ),
            if (bigName > 0)
              Positioned(
                left: 16,
                right: 16,
                bottom: 12,
                child: Opacity(
                  opacity: bigName,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: expanded * 0.6),
                    child: FitDisplayText(
                      name,
                      maxSize: 118,
                      minSize: 32,
                      color: Colors.white,
                      height: 0.84,
                    ),
                  ),
                ),
              ),
            if (barName > 0)
              Positioned(
                left: 16 + 48 + 12,
                right: 16,
                top: top,
                height: barHeight,
                child: ExcludeSemantics(
                  child: Opacity(
                    opacity: barName,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FitDisplayText(
                        name,
                        maxSize: 28,
                        minSize: 14,
                        maxLines: 1,
                        height: 1.0,
                        color: kPaper,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _LooksTab extends StatelessWidget {
  final HeroEntry hero;
  final List<HeroLook> looks;
  final String? first;

  const _LooksTab({required this.hero, required this.looks, this.first});

  @override
  Widget build(BuildContext context) {
    if (looks.isEmpty) {
      return const SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.only(top: 48),
          child: EmptyState(
            icon: Icons.image_not_supported_outlined,
            title: 'No skins listed',
          ),
        ),
      );
    }
    // Looks without a package go last.
    int order(HeroLook look) =>
        look.name == first ? 0 : (look.sc.isNotEmpty ? 1 : 2);
    final sorted = [
      for (var i = 0; i < 3; i++) ...looks.where((look) => order(look) == i)
    ];
    return sliverCentered(
      SliverList.separated(
        itemCount: sorted.length,
        separatorBuilder: (_, __) => const SizedBox(height: 4),
        itemBuilder: (context, i) => _LookCard(
          key: ValueKey(sorted[i].name),
          hero: hero,
          look: sorted[i],
        ),
      ),
    );
  }
}

class _LookCard extends StatelessWidget {
  final HeroEntry hero;
  final HeroLook look;

  const _LookCard({super.key, required this.hero, required this.look});

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final id = hero.heroInfo.id;
    final name = look.name;
    final active = context.select((AppState s) => s.isActiveSkin(id, name));
    final outdated = context.select((AppState s) => s.isOutdatedSkin(id, name));
    final operation = context
        .select((AppState s) => s.operationFor(AppState.skinKey(id, name)));
    final saved = context.select((AppState s) => s.isFavorite(id, name));
    final pkg = context.select((AppState s) => s.packageFor(look.sc));
    final meta = packageMeta(pkg, look.sc);
    final item = Favorite(
      heroName: hero.heroInfo.name,
      heroId: id,
      skinName: name,
      skinImage: look.image,
      skinSc: look.sc,
    );

    return ArtworkCard(
      title: look.title,
      subtitle: look.type,
      description: look.note,
      imageUrl: look.image,
      meta: meta.text,
      warning: meta.note,
      active: active,
      outdated: outdated,
      unavailable: look.sc.isEmpty || (pkg != null && !pkg.available),
      quiet: look.sc.isEmpty,
      enabled: !operation.running,
      progress: operation.progress,
      finished: operation.finished,
      favorite: saved,
      onFavorite: () =>
          saved ? state.removeFavorite(item) : state.addFavorite(item),
      onAction: () => state.injectSkin(item),
      onRestore: () => state.restoreSkin(id, name),
    );
  }
}

class _AboutTab extends StatelessWidget {
  final HeroEntry hero;

  const _AboutTab({required this.hero});

  @override
  Widget build(BuildContext context) {
    final cs = context.colors;
    final text = context.text;
    final info = hero.heroInfo;
    final b = info.baseStats;

    final stats = <MapEntry<String, String>>[
      MapEntry('HP', b.hp),
      MapEntry('HP per second', b.hpRegen),
      MapEntry('Mana', b.mana),
      MapEntry('Mana per second', b.manaRegen),
      MapEntry('Physical attack', b.physicalAttack),
      MapEntry('Physical defense', b.physicalDefense),
      MapEntry('Movement speed', b.movementSpeed),
    ].where((e) => e.value.isNotEmpty).toList();

    final facts = <MapEntry<String, String>>[
      MapEntry('Role', info.role),
      MapEntry('Lane', info.lane),
      MapEntry('Specialty', info.specialty),
      MapEntry('Price', info.price),
      MapEntry('Released', info.releaseDate),
    ].where((e) => e.value.isNotEmpty).toList();

    final skills = hero.skill.skillInfo;

    return sliverCentered(SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (info.quote.isNotEmpty) ...[
              Text(
                info.quote,
                style: text.bodyLarge?.copyWith(
                  color: cs.onSurfaceVariant,
                  fontStyle: FontStyle.italic,
                ),
              ),
              const SizedBox(height: 24),
            ],
            if (facts.isNotEmpty) ...[
              Text('Details', style: text.titleMedium),
              const SizedBox(height: 8),
              for (final f in facts)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 112,
                        child: Text(
                          f.key,
                          style: text.bodyMedium
                              ?.copyWith(color: cs.onSurfaceVariant),
                        ),
                      ),
                      Expanded(child: Text(f.value, style: text.bodyMedium)),
                    ],
                  ),
                ),
              const SizedBox(height: 24),
            ],
            if (stats.isNotEmpty) ...[
              Text('Base stats', style: text.titleMedium),
              const SizedBox(height: 12),
              LayoutBuilder(
                builder: (context, c) => Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    for (final s in stats)
                      Container(
                        width: (c.maxWidth - 4) / 2,
                        padding: const EdgeInsets.all(16),
                        color: context.panel,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s.value,
                              style: text.titleLarge
                                  ?.copyWith(color: context.onPanel),
                            ),
                            Text(
                              s.key,
                              style: text.bodySmall
                                  ?.copyWith(color: context.onPanelMuted),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
            ],
            if (skills.isNotEmpty) ...[
              Text('Skills', style: text.titleMedium),
              const SizedBox(height: 12),
              for (var i = 0; i < skills.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 48,
                        height: 48,
                        child: AppImage(
                          url: skills[i].icons.isEmpty
                              ? ''
                              : skills[i].icons.first,
                          sourceAspect: 1,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(skills[i].name, style: text.titleSmall),
                            if (i < hero.skill.skillType.length &&
                                hero.skill.skillType[i].isNotEmpty)
                              Text(
                                hero.skill.skillType[i],
                                style: text.labelMedium
                                    ?.copyWith(color: cs.onSurfaceVariant),
                              ),
                            const SizedBox(height: 4),
                            Text(
                              skills[i].description,
                              style: text.bodyMedium
                                  ?.copyWith(color: cs.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
            if (facts.isEmpty && stats.isEmpty && skills.isEmpty)
              const EmptyState(
                icon: Icons.info_outline_rounded,
                title: 'No details available',
              ),
          ],
        ),
      ),
    ));
  }
}
