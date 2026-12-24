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

  /// Shared element tag of the tile this page opened from.
  final Object heroTag;

  const HeroDetailScreen(
      {super.key, required this.hero, required this.heroTag});

  @override
  State<HeroDetailScreen> createState() => _HeroDetailScreenState();
}

class _HeroDetailScreenState extends State<HeroDetailScreen> {
  static const _barHeight = 64.0;

  int _tab = 0;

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

    final Widget body;
    switch (_tab) {
      case 0:
        body = _SkinsTab(hero: hero);
      case 1:
        body = _CustomTab(hero: hero);
      case 2:
        body = _TransformsTab(hero: hero);
      default:
        body = _AboutTab(hero: hero);
    }

    return Scaffold(
      body: OperationHost(
        safeBottom: true,
        child: CustomScrollView(
          slivers: [
            SliverAppBar(
              pinned: true,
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
                  labels: const ['Skins', 'Custom', 'Transforms', 'About'],
                  selected: _tab,
                  onSelected: (i) => setState(() => _tab = i),
                ),
              ),
            ),
            body,
            SliverToBoxAdapter(child: SizedBox(height: bottom)),
          ],
        ),
      ),
    );
  }
}

/// Art with a gentle parallax that melts into a compact ink bar holding the
/// hero name. The back button lives in the app bar itself.
class _DetailHeader extends StatelessWidget {
  final HeroEntry hero;
  final Object heroTag;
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
        if (animate) {
          image = Hero(
            tag: heroTag,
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

String _skinLink(HeroEntry hero, Skin skin) {
  for (final d in hero.defaultSkins) {
    if (d.skinInfo == skin.id) return d.sc;
  }
  for (final group in hero.skinToSkin) {
    for (final s in group) {
      if (s.skinInfo == skin.id) return s.sc;
    }
  }
  return '';
}

Skin? _skinForId(HeroEntry hero, int? id) {
  if (id == null) return null;
  for (final s in hero.skins) {
    if (s.id == id) return s;
  }
  return null;
}

class _SkinsTab extends StatelessWidget {
  final HeroEntry hero;

  const _SkinsTab({required this.hero});

  @override
  Widget build(BuildContext context) {
    if (hero.skins.isEmpty) {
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
    // Skins without a package go last.
    final skins = [
      for (final s in hero.skins)
        if (_skinLink(hero, s).isNotEmpty) s,
      for (final s in hero.skins)
        if (_skinLink(hero, s).isEmpty) s,
    ];
    return sliverCentered(
      SliverList.separated(
        itemCount: skins.length,
        separatorBuilder: (_, __) => const SizedBox(height: 4),
        itemBuilder: (context, i) => _SkinTile(hero: hero, skin: skins[i]),
      ),
    );
  }
}

class _SkinTile extends StatelessWidget {
  final HeroEntry hero;
  final Skin skin;

  const _SkinTile({required this.hero, required this.skin});

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final id = hero.heroInfo.id;
    final sc = _skinLink(hero, skin);
    final active =
        context.select((AppState s) => s.isActiveSkin(id, skin.name));
    final outdated =
        context.select((AppState s) => s.isOutdatedSkin(id, skin.name));
    final operation =
        context.select((AppState s) => s.skinOperation(id, skin.name));
    final saved = context.select((AppState s) => s.isFavorite(id, skin.name));
    final pkg = context.select((AppState s) => s.packageFor(sc));
    final meta = packageMeta(pkg, sc);

    return ArtworkCard(
      title: skin.name,
      subtitle: skin.type,
      imageUrl: skin.image,
      meta: meta.text,
      metaWarn: meta.warn,
      warning: meta.note,
      active: active,
      outdated: outdated,
      unavailable: sc.isEmpty || (pkg != null && !pkg.available),
      quiet: sc.isEmpty,
      busy: operation.progress != null,
      progress: operation.progress?.overallFraction,
      progressLabel: operation.progress?.stepLabel ?? '',
      enabled: !operation.running,
      favorite: saved,
      onFavorite: () {
        if (state.isFavorite(id, skin.name)) {
          state.removeFavorite(id, skin.name);
        } else {
          state.addFavorite(hero, skin.name, skin.image, sc);
        }
      },
      onAction: () => state.injectSkin(hero, skin.name, skin.image, sc),
      onRestore: () => state.restoreSkin(id, skin.name),
    );
  }
}

class _CustomTab extends StatelessWidget {
  final HeroEntry hero;

  const _CustomTab({required this.hero});

  @override
  Widget build(BuildContext context) {
    if (hero.customSkins.isEmpty) {
      return const SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.only(top: 48),
          child: EmptyState(
            icon: Icons.auto_awesome_outlined,
            title: 'No custom skins yet',
            message: 'Community-made looks for this hero will appear here.',
          ),
        ),
      );
    }
    return sliverCentered(
      SliverList.separated(
        itemCount: hero.customSkins.length,
        separatorBuilder: (_, __) => const SizedBox(height: 4),
        itemBuilder: (context, i) =>
            _CustomTile(hero: hero, custom: hero.customSkins[i]),
      ),
    );
  }
}

class _CustomTile extends StatelessWidget {
  final HeroEntry hero;
  final CustomSkin custom;

  const _CustomTile({required this.hero, required this.custom});

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final id = hero.heroInfo.id;
    final sc = custom.sc;
    final active =
        context.select((AppState s) => s.isActiveSkin(id, custom.name));
    final outdated =
        context.select((AppState s) => s.isOutdatedSkin(id, custom.name));
    final operation =
        context.select((AppState s) => s.skinOperation(id, custom.name));
    final saved = context.select((AppState s) => s.isFavorite(id, custom.name));
    final pkg = context.select((AppState s) => s.packageFor(sc));
    final meta = packageMeta(pkg, sc);

    return ArtworkCard(
      title: custom.name,
      subtitle: custom.author.isEmpty
          ? 'Custom skin'
          : 'Custom skin · ${custom.author}',
      description: custom.note,
      imageUrl: custom.image,
      meta: meta.text,
      metaWarn: meta.warn,
      warning: meta.note,
      active: active,
      outdated: outdated,
      unavailable: sc.isEmpty || (pkg != null && !pkg.available),
      quiet: sc.isEmpty,
      busy: operation.progress != null,
      progress: operation.progress?.overallFraction,
      progressLabel: operation.progress?.stepLabel ?? '',
      enabled: !operation.running,
      favorite: saved,
      onFavorite: () {
        if (state.isFavorite(id, custom.name)) {
          state.removeFavorite(id, custom.name);
        } else {
          state.addFavorite(hero, custom.name, custom.image, sc);
        }
      },
      onAction: () => state.injectSkin(hero, custom.name, custom.image, sc),
      onRestore: () => state.restoreSkin(id, custom.name),
    );
  }
}

class _TransformsTab extends StatelessWidget {
  final HeroEntry hero;

  const _TransformsTab({required this.hero});

  @override
  Widget build(BuildContext context) {
    final forms = hero.transforms;
    final groups = hero.skinToSkin.where((g) => g.isNotEmpty).toList();
    if (forms.isEmpty && groups.isEmpty) {
      return const SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.only(top: 48),
          child: EmptyState(
            icon: Icons.swap_horiz_rounded,
            title: 'No transforms',
            message: 'Transformed looks for this hero will appear here.',
          ),
        ),
      );
    }
    return sliverCentered(
      SliverList.separated(
        itemCount: forms.length + groups.length,
        separatorBuilder: (_, __) => const SizedBox(height: 4),
        itemBuilder: (context, i) {
          if (i < forms.length) {
            return _FormTile(hero: hero, form: forms[i]);
          }
          final group = groups[i - forms.length];
          return _TransformTile(
            hero: hero,
            from: _skinForId(hero, group.first.skinInfo),
            to: _skinForId(hero, group.last.skinInfo),
            sc: group.last.sc,
          );
        },
      ),
    );
  }
}

/// A transformed form: installed and restored like a normal skin, so a hero
/// has one active look across the Skins and Transforms tabs.
class _FormTile extends StatelessWidget {
  final HeroEntry hero;
  final TransformSkin form;

  const _FormTile({required this.hero, required this.form});

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final id = hero.heroInfo.id;
    final label = form.label;
    final sc = form.sc;
    final active = context.select((AppState s) => s.isActiveSkin(id, label));
    final outdated =
        context.select((AppState s) => s.isOutdatedSkin(id, label));
    final operation =
        context.select((AppState s) => s.skinOperation(id, label));
    final saved = context.select((AppState s) => s.isFavorite(id, label));
    final pkg = context.select((AppState s) => s.packageFor(sc));
    final meta = packageMeta(pkg, sc);

    return ArtworkCard(
      title: form.name,
      subtitle: form.stage.isEmpty ? 'Transformed' : form.stage,
      imageUrl: form.image,
      meta: meta.text,
      metaWarn: meta.warn,
      warning: meta.note,
      active: active,
      outdated: outdated,
      unavailable: sc.isEmpty || (pkg != null && !pkg.available),
      quiet: sc.isEmpty,
      busy: operation.progress != null,
      progress: operation.progress?.overallFraction,
      progressLabel: operation.progress?.stepLabel ?? '',
      enabled: !operation.running,
      favorite: saved,
      onFavorite: () {
        if (state.isFavorite(id, label)) {
          state.removeFavorite(id, label);
        } else {
          state.addFavorite(hero, label, form.image, sc);
        }
      },
      onAction: () => state.injectSkin(hero, label, form.image, sc),
      onRestore: () => state.restoreSkin(id, label),
    );
  }
}

class _TransformTile extends StatelessWidget {
  final HeroEntry hero;
  final Skin? from;
  final Skin? to;
  final String sc;

  const _TransformTile({
    required this.hero,
    required this.from,
    required this.to,
    required this.sc,
  });

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final label = '${from?.name ?? '?'} → ${to?.name ?? '?'}';
    final active =
        context.select((AppState s) => s.isActiveSkin(hero.heroInfo.id, label));
    final outdated = context
        .select((AppState s) => s.isOutdatedSkin(hero.heroInfo.id, label));
    final operation = context
        .select((AppState s) => s.skinOperation(hero.heroInfo.id, label));
    final pkg = context.select((AppState s) => s.packageFor(sc));
    final meta = packageMeta(pkg, sc);
    final f = from;
    final t = to;
    final usable = f != null && t != null && sc.isNotEmpty;

    return ArtworkCard(
      title: t?.name ?? 'Unknown skin',
      subtitle: 'From ${f?.name ?? 'unknown skin'}',
      imageUrl: t?.image ?? '',
      meta: meta.text,
      metaWarn: meta.warn,
      warning: meta.note,
      actionLabel: 'Transform',
      active: active,
      outdated: outdated,
      onRestore: () => state.restoreSkin(hero.heroInfo.id, label),
      unavailable: !usable || (pkg != null && !pkg.available),
      busy: operation.progress != null,
      progress: operation.progress?.overallFraction,
      progressLabel: operation.progress?.stepLabel ?? '',
      enabled: !operation.running,
      onAction: (f != null && t != null && sc.isNotEmpty)
          ? () => state.injectSkinToSkin(hero, f.name, t.name, sc)
          : null,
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
