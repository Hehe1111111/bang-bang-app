import 'models.dart';

enum CatalogSource {
  bundled('Built in'),
  library('Online list');

  const CatalogSource(this.label);
  final String label;
}

enum PackageHealth {
  good('Complete'),
  partial('Partial'),
  old('Older build'),
  missing('Unavailable');

  const PackageHealth(this.label);
  final String label;
}

/// What the library knows about one skin package.
class PackageInfo {
  /// Download size in bytes.
  final int size;

  /// Git blob id, used as the checksum of the downloaded file.
  final String blobSha;
  final int fileCount;

  /// 0-100, from completeness, hero match and age.
  final int score;

  /// `yyyy-MM` of the newest asset inside the archive, or empty.
  final String built;
  final PackageHealth health;

  /// Other links to the identical file, for when the first one is gone.
  final List<String> alt;

  const PackageInfo({
    this.size = 0,
    this.blobSha = '',
    this.fileCount = 0,
    this.score = 0,
    this.built = '',
    this.health = PackageHealth.good,
    this.alt = const [],
  });

  factory PackageInfo.fromJson(Map<String, dynamic> json) => PackageInfo(
        size: json['size'] as int? ?? 0,
        blobSha: json['blob'] as String? ?? '',
        fileCount: json['files'] as int? ?? 0,
        score: json['score'] as int? ?? 0,
        built: json['built'] as String? ?? '',
        health: PackageHealth.values.asNameMap()[json['health']] ??
            PackageHealth.good,
        alt: (json['alt'] as List? ?? const []).cast<String>(),
      );

  bool get available => health != PackageHealth.missing;

  String get sizeLabel {
    final mb = size / (1024 * 1024);
    if (mb >= 10) return '${mb.round()} MB';
    if (mb >= 1) return '${mb.toStringAsFixed(1)} MB';
    return '${(size / 1024).ceil()} KB';
  }
}

class Catalog {
  final DateTime generated;
  final CatalogSource source;
  final List<HeroEntry> heroes;
  final Map<CosmeticCategory, List<CosmeticItem>> cosmetics;

  /// Keyed by the `sc` link used in [heroes] and [cosmetics].
  final Map<String, PackageInfo> packages;

  Catalog({
    required this.generated,
    required this.source,
    required this.heroes,
    required this.cosmetics,
    required this.packages,
  });

  factory Catalog.fromJson(Map<String, dynamic> json, CatalogSource source) {
    if (json['schema'] != 1) {
      throw FormatException('Unsupported catalog schema ${json['schema']}');
    }
    final lists = json['lists'] as Map<String, dynamic>;
    return Catalog(
      generated: DateTime.parse(json['generated'] as String),
      source: source,
      heroes: (json['heroes'] as List)
          .map((e) => HeroEntry.fromJson(e as Map<String, dynamic>))
          .toList()
        ..sort((a, b) {
          final order = a.heroInfo.name
              .toLowerCase()
              .compareTo(b.heroInfo.name.toLowerCase());
          return order != 0 ? order : a.heroInfo.id.compareTo(b.heroInfo.id);
        }),
      cosmetics: {
        for (final c in CosmeticCategory.values)
          if (c != CosmeticCategory.newlyAdded)
            c: (lists[c.id] as List? ?? const [])
                .map((e) => CosmeticItem.fromJson(e as Map<String, dynamic>))
                .toList(),
      },
      packages: (json['packages'] as Map<String, dynamic>).map((k, v) =>
          MapEntry(k, PackageInfo.fromJson(v as Map<String, dynamic>))),
    );
  }
}
