import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/catalog.dart';
import '../models/models.dart';
import '../theme/app_theme.dart';
import 'app_image.dart';

/// Where the face sits in cover-cropped skin art (near the top centre).
const Alignment kArtAlign = Alignment(0, -0.76);

/// Puts the hero's face near the middle of a tile, which shows about half of
/// the landscape splash.
Alignment heroArtAlign(HeroEntry hero) =>
    Alignment((hero.heroInfo.artFocus * 4 - 2).clamp(-1.0, 1.0).toDouble(), -0.3);

/// Decode height (logical px) of hero art in grid tiles. The detail header
/// shows the same decode first, so the shared element never reloads.
const double kTileDecodeHeight = 240;

/// Haptic tap that never throws (tests, devices without a vibrator).
void buzz(Future<void> Function() kind) {
  kind().catchError((Object _) {});
}

void showSnack(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

String _two(int n) => n.toString().padLeft(2, '0');

String formatDate(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}';

String formatDateTime(int millis) {
  final d = DateTime.fromMillisecondsSinceEpoch(millis);
  return '${formatDate(d)} ${_two(d.hour)}:${_two(d.minute)}';
}

String formatBytes(int bytes) {
  final mb = bytes / (1024 * 1024);
  if (mb >= 1024) return '${(mb / 1024).toStringAsFixed(1)} GB';
  if (mb >= 10) return '${mb.round()} MB';
  if (mb >= 1) return '${mb.toStringAsFixed(1)} MB';
  return '${(bytes / 1024).ceil()} KB';
}

/// Official splash first, then bundled hero art, skin images and the icon.
String heroArtwork(HeroEntry hero) {
  if (isUsableImageUrl(hero.heroInfo.art)) return hero.heroInfo.art;
  // Older Dori catalogs only have an image for Seabreeze Whimsy.
  if (hero.heroInfo.id == 134 && hero.heroInfo.name.toLowerCase() == 'dori') {
    return doriBaseArtwork;
  }
  for (final s in hero.skins) {
    if (isUsableImageUrl(s.image)) return s.image;
  }
  return hero.heroInfo.portraitIcon;
}

/// Width over height of the file behind [heroArtwork].
double heroArtAspect(HeroEntry hero) {
  final art = heroArtwork(hero);
  if (art == doriBaseArtwork) return 240 / 390;
  return art == hero.heroInfo.portraitIcon ? 1 : 16 / 9;
}

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec', //
];

String _builtLabel(String built) {
  final m = RegExp(r'^(\d{4})-(\d{1,2})$').firstMatch(built);
  if (m == null) return built;
  final month = int.parse(m.group(2)!);
  if (month < 1 || month > 12) return built;
  return '${_months[month - 1]} ${m.group(1)}';
}

/// One quiet metadata line for a package link, plus a warning note when the
/// package is partial, old, missing or has no link. [warn] mirrors the note.
({String text, bool warn, String note}) packageMeta(PackageInfo? pkg, String sc) {
  if (sc.isEmpty) {
    return (text: '', warn: true, note: 'No package for this item');
  }
  if (pkg == null) {
    return (text: 'Not in library index', warn: false, note: '');
  }
  final text = [
    if (pkg.available) pkg.sizeLabel,
    if (pkg.built.isNotEmpty) 'built ${_builtLabel(pkg.built)}',
  ].join(', ');
  final note = switch (pkg.health) {
    PackageHealth.partial => 'Partial package',
    PackageHealth.old => 'Older build',
    PackageHealth.missing => 'Unavailable',
    PackageHealth.good => '',
  };
  return (text: text, warn: note.isNotEmpty, note: note);
}

/// Opens a detail page; no slide when the system asks for no animation.
Route<void> detailRoute(BuildContext context, Widget page) {
  if (MediaQuery.disableAnimationsOf(context)) {
    return PageRouteBuilder<void>(
      pageBuilder: (_, __, ___) => page,
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
    );
  }
  return MaterialPageRoute<void>(builder: (_) => page);
}

/// Keeps a sliver to a readable column on wide screens.
Widget sliverCentered(Widget sliver, {double maxWidth = 640}) {
  return SliverLayoutBuilder(
    builder: (context, c) {
      final side = math.max(0.0, (c.crossAxisExtent - maxWidth) / 2);
      return SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: side),
        sliver: sliver,
      );
    },
  );
}

/// Subtle dark scrim at the bottom so white text on artwork stays readable.
class Scrim extends StatelessWidget {
  const Scrim({super.key});

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: [0.45, 1.0],
          colors: [Color(0x0015130F), Color(0xCC15130F)],
        ),
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.message = '',
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.colors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: cs.onSurfaceVariant),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: context.text.titleMedium,
            ),
            if (message.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                message,
                textAlign: TextAlign.center,
                style: context.text.bodyMedium
                    ?.copyWith(color: cs.onSurfaceVariant),
              ),
            ],
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 24),
              FilledButton(onPressed: onAction, child: Text(actionLabel!)),
            ],
          ],
        ),
      ),
    );
  }
}
