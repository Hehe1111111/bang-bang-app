import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../services/install_plan.dart';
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

  const HeroDetailScreen({super.key, required this.hero, required this.heroTag});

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
    ].where((e) => e.isNotEmpty).toList();
    final cs = context.colors;

    final Widget body;
    switch (_tab) {
      case 0:
        body = _SkinsTab(hero: hero);
      case 1:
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
                  labels: const ['Skins', 'Transforms', 'About'],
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
    final state = context.watch<AppState>();
    final op = state.operation;
    final id = hero.heroInfo.id;
    final sc = _skinLink(hero, skin);
    final pkg = sc.isEmpty ? null : state.packageFor(sc);
    final meta = packageMeta(pkg, sc);

    return ArtworkCard(
      title: skin.name,
      subtitle: skin.type,
      imageUrl: skin.image,
      meta: meta.text,
      metaWarn: meta.warn,
      warning: meta.note,
      active: state.isActiveSkin(id, skin.name),
      unavailable: sc.isEmpty || (pkg != null && !pkg.available),
      quiet: sc.isEmpty,
      busy: op.running && op.activeKey == '$id:${skin.name}',
      progress: op.overallFraction,
      progressLabel: op.stepLabel,
      enabled: !op.running,
      favorite: state.isFavorite(id, skin.name),
      onFavorite: () {
        if (state.isFavorite(id, skin.name)) {
          state.removeFavorite(id, skin.name);
        } else {
          state.addFavorite(hero, skin.name, skin.image, sc);
        }
      },
      onAction: () => _install(context, state),
    );
  }

  Future<void> _install(BuildContext context, AppState state) async {
    final plan = installPlanFor(hero, skin.id);
    if (!plan.needsChoice) {
      return state.injectSkin(hero, skin.name, skin.image,
          _skinLink(hero, skin));
    }
    final picked = await _pickSlot(context, state, plan);
    if (picked == null) return;
    await state.setSlotChoice(hero.heroInfo.id, picked);
    final slot = plan.slotFor(picked);
    if (slot != null) {
      final from = _skinForId(hero, slot.slotSkinId);
      return state.injectSkinToSkin(
          hero, from?.name ?? 'Owned skin', skin.name, slot.targetSc,
          restoreSc: slot.restoreSc);
    }
    if (plan.defaultSc.isEmpty) return;
    return state.injectSkin(hero, skin.name, skin.image, plan.defaultSc);
  }

  /// Slot skin id, 0 for "None of these", null when dismissed.
  Future<int?> _pickSlot(
      BuildContext context, AppState state, InstallPlan plan) {
    final remembered = state.slotChoice(hero.heroInfo.id);
    return showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (context) {
        final cs = context.colors;
        final noDefault = plan.defaultSc.isEmpty;
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text('Which of these do you own?',
                      style: Theme.of(context).textTheme.titleMedium),
                ),
                for (final s in plan.slots)
                  Builder(builder: (context) {
                    final skin = _skinForId(hero, s.slotSkinId);
                    return ListTile(
                      leading: SizedBox(
                        width: 48,
                        height: 48,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: AppImage(url: skin?.image ?? ''),
                        ),
                      ),
                      title: Text(skin?.name ?? 'Unknown skin'),
                      selected: remembered == s.slotSkinId,
                      trailing: remembered == s.slotSkinId
                          ? Icon(Icons.check_rounded, color: cs.primary)
                          : null,
                      onTap: () => Navigator.pop(context, s.slotSkinId),
                    );
                  }),
                ListTile(
                  leading: const SizedBox(
                      width: 48, height: 48, child: Icon(Icons.block_rounded)),
                  title: const Text('None of these'),
                  subtitle: noDefault ? const Text('Needs one of these skins') : null,
                  enabled: !noDefault,
                  selected: remembered == 0,
                  trailing: remembered == 0
                      ? Icon(Icons.check_rounded, color: cs.primary)
                      : null,
                  onTap: noDefault ? null : () => Navigator.pop(context, 0),
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _TransformsTab extends StatelessWidget {
  final HeroEntry hero;

  const _TransformsTab({required this.hero});

  @override
  Widget build(BuildContext context) {
    final groups = hero.skinToSkin.where((g) => g.isNotEmpty).toList();
    if (groups.isEmpty) {
      return const SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.only(top: 48),
          child: EmptyState(
            icon: Icons.swap_horiz_rounded,
            title: 'No transforms',
            message: 'This hero has no skin to skin packages.',
          ),
        ),
      );
    }
    // One tile per target: group.first -> each of group[1..].
    final pairs = [
      for (final g in groups)
        for (final t in g.skip(1)) (g.first, t),
    ];
    return sliverCentered(
      SliverList.separated(
        itemCount: pairs.length,
        separatorBuilder: (_, __) => const SizedBox(height: 4),
        itemBuilder: (context, i) {
          final (slot, target) = pairs[i];
          return _TransformTile(
            hero: hero,
            from: _skinForId(hero, slot.skinInfo),
            to: _skinForId(hero, target.skinInfo),
            sc: target.sc,
            restoreSc: slot.sc,
          );
        },
      ),
    );
  }
}

class _TransformTile extends StatelessWidget {
  final HeroEntry hero;
  final Skin? from;
  final Skin? to;
  final String sc;
  final String restoreSc;

  const _TransformTile({
    required this.hero,
    required this.from,
    required this.to,
    required this.sc,
    this.restoreSc = '',
  });

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final op = state.operation;
    final label = '${from?.name ?? '?'} → ${to?.name ?? '?'}';
    final pkg = sc.isEmpty ? null : state.packageFor(sc);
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
      unavailable: !usable || (pkg != null && !pkg.available),
      busy: op.running && op.activeKey == '${hero.heroInfo.id}:$label',
      progress: op.overallFraction,
      progressLabel: op.stepLabel,
      enabled: !op.running,
      onAction: (f != null && t != null && sc.isNotEmpty)
          ? () => state.injectSkinToSkin(hero, f.name, t.name, sc,
              restoreSc: restoreSc)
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
      MapEntry('Mana', b.mana),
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
