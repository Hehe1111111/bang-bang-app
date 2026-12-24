class BaseStats {
  final String hp;
  final String mana;
  final String physicalAttack;
  final String physicalDefense;
  final String movementSpeed;

  /// Health and mana restored per second; '' when the hero has none.
  final String hpRegen;
  final String manaRegen;

  const BaseStats({
    this.hp = '',
    this.mana = '',
    this.physicalAttack = '',
    this.physicalDefense = '',
    this.movementSpeed = '',
    this.hpRegen = '',
    this.manaRegen = '',
  });

  factory BaseStats.fromJson(Map<String, dynamic> json) => BaseStats(
        hp: json['hp'] as String? ?? '',
        mana: json['mana'] as String? ?? '',
        physicalAttack: json['physicalAttack'] as String? ?? '',
        physicalDefense: json['physicalDefense'] as String? ?? '',
        movementSpeed: json['movementSpeed'] as String? ?? '',
        hpRegen: json['hpRegen'] as String? ?? '',
        manaRegen: json['manaRegen'] as String? ?? '',
      );
}

class HeroInfo {
  final int id;
  final String name;
  final String portraitIcon;

  /// Landscape splash art, or '' when the catalog has none.
  final String art;

  /// Where the face is in [art]: 0 is the left edge, 1 the right edge.
  final double artFocus;
  final String price;
  final String lane;
  final String role;
  final String specialty;
  final String quote;
  final String releaseDate;
  final BaseStats baseStats;

  const HeroInfo({
    this.id = 0,
    this.name = '',
    this.portraitIcon = '',
    this.art = '',
    this.artFocus = 0.5,
    this.price = '',
    this.lane = '',
    this.role = '',
    this.specialty = '',
    this.quote = '',
    this.releaseDate = '',
    this.baseStats = const BaseStats(),
  });

  factory HeroInfo.fromJson(Map<String, dynamic> json) => HeroInfo(
        id: json['id'] as int? ?? 0,
        name: json['name'] as String? ?? '',
        portraitIcon: json['portraitIcon'] as String? ?? '',
        art: json['art'] as String? ?? '',
        artFocus: (json['artFocus'] as num?)?.toDouble() ?? 0.5,
        price: json['price'] as String? ?? '',
        lane: json['lane'] as String? ?? '',
        role: json['role'] as String? ?? '',
        specialty: json['specialty'] as String? ?? '',
        quote: json['quote'] as String? ?? '',
        releaseDate: json['releaseDate'] as String? ?? '',
        baseStats: json['baseStats'] is Map<String, dynamic>
            ? BaseStats.fromJson(json['baseStats'] as Map<String, dynamic>)
            : const BaseStats(),
      );
}

class SkillInfo {
  final String name;
  final String description;
  final List<String> icons;

  const SkillInfo({
    this.name = '',
    this.description = '',
    this.icons = const [],
  });

  factory SkillInfo.fromJson(Map<String, dynamic> json) => SkillInfo(
        name: json['name'] as String? ?? '',
        description: json['description'] as String? ?? '',
        icons: (json['icons'] as List?)?.cast<String>() ?? const [],
      );
}

class Skill {
  final List<String> skillType;
  final List<SkillInfo> skillInfo;

  const Skill({
    this.skillType = const [],
    this.skillInfo = const [],
  });

  factory Skill.fromJson(Map<String, dynamic> json) => Skill(
        skillType: (json['skillType'] as List?)?.cast<String>() ?? const [],
        skillInfo: (json['skillInfo'] as List? ?? const [])
            .map((e) => SkillInfo.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

class Skin {
  final String name;
  final String image;
  final String type;
  final int id;

  const Skin({
    this.name = '',
    this.image = '',
    this.type = '',
    this.id = 0,
  });

  factory Skin.fromJson(Map<String, dynamic> json) => Skin(
        name: json['name'] as String? ?? '',
        image: json['image'] as String? ?? '',
        type: json['type'] as String? ?? '',
        id: json['id'] as int? ?? 0,
      );
}

class DefaultSkin {
  final int skinInfo;
  final String sc;

  const DefaultSkin({this.skinInfo = 0, this.sc = ''});

  factory DefaultSkin.fromJson(Map<String, dynamic> json) => DefaultSkin(
        skinInfo: json['skinInfo'] as int? ?? 0,
        sc: json['sc'] as String? ?? '',
      );
}

class CustomSkin {
  final String name;
  final String author;
  final String note;
  final String image;
  final String sc;

  const CustomSkin({
    this.name = '',
    this.author = '',
    this.note = '',
    this.image = '',
    this.sc = '',
  });

  factory CustomSkin.fromJson(Map<String, dynamic> json) => CustomSkin(
        name: json['name'] as String? ?? '',
        author: json['author'] as String? ?? '',
        note: json['note'] as String? ?? '',
        image: json['image'] as String? ?? '',
        sc: json['sc'] as String? ?? '',
      );
}

/// The transformed form of a skin, packaged apart from the normal one.
class TransformSkin {
  final String name;
  final String stage;

  /// Id of the skin in [HeroEntry.skins] this is the form of.
  final int base;
  final String image;
  final String sc;

  const TransformSkin({
    this.name = '',
    this.stage = '',
    this.base = 0,
    this.image = '',
    this.sc = '',
  });

  /// Name it is installed and saved under, apart from the normal skin's.
  String get label => '$name · ${stage.isEmpty ? 'Transformed' : stage}';

  factory TransformSkin.fromJson(Map<String, dynamic> json) => TransformSkin(
        name: json['name'] as String? ?? '',
        stage: json['stage'] as String? ?? '',
        base: json['base'] as int? ?? 0,
        image: json['image'] as String? ?? '',
        sc: json['sc'] as String? ?? '',
      );
}

enum LookKind {
  skin('Skins'),
  custom('Custom'),
  transform('Transforms');

  const LookKind(this.label);

  final String label;
}

/// Anything that can be installed on a hero: a skin, a custom skin or a
/// transformed form. A hero wears one of them at a time.
class HeroLook {
  final LookKind kind;

  /// Name it is installed and saved under.
  final String name;
  final String title;
  final String type;
  final String note;
  final String image;

  /// Package link, or '' when there is none.
  final String sc;

  const HeroLook({
    required this.kind,
    required this.name,
    required this.image,
    required this.sc,
    String? title,
    this.type = '',
    this.note = '',
  }) : title = title ?? name;
}

class HeroEntry {
  final HeroInfo heroInfo;
  final Skill skill;
  final List<Skin> skins;
  final List<DefaultSkin> defaultSkins;
  final List<CustomSkin> customSkins;
  final List<TransformSkin> transforms;

  const HeroEntry({
    this.heroInfo = const HeroInfo(),
    this.skill = const Skill(),
    this.skins = const [],
    this.defaultSkins = const [],
    this.customSkins = const [],
    this.transforms = const [],
  });

  List<HeroLook> get looks {
    // The first link listed for a skin counts.
    final links = {for (final d in defaultSkins.reversed) d.skinInfo: d.sc};
    return [
      for (final s in skins)
        HeroLook(
          kind: LookKind.skin,
          name: s.name,
          type: s.type,
          image: s.image,
          sc: links[s.id] ?? '',
        ),
      for (final c in customSkins)
        HeroLook(
          kind: LookKind.custom,
          name: c.name,
          type: c.author.isEmpty ? 'Custom skin' : 'Custom skin · ${c.author}',
          note: c.note,
          image: c.image,
          sc: c.sc,
        ),
      for (final t in transforms)
        HeroLook(
          kind: LookKind.transform,
          name: t.label,
          title: t.name,
          type: t.stage.isEmpty ? 'Transformed' : t.stage,
          image: t.image,
          sc: t.sc,
        ),
    ];
  }

  factory HeroEntry.fromJson(Map<String, dynamic> json) => HeroEntry(
        heroInfo: json['heroInfo'] is Map<String, dynamic>
            ? HeroInfo.fromJson(json['heroInfo'] as Map<String, dynamic>)
            : const HeroInfo(),
        skill: json['skill'] is Map<String, dynamic>
            ? Skill.fromJson(json['skill'] as Map<String, dynamic>)
            : const Skill(),
        skins: (json['skins'] as List? ?? const [])
            .map((e) => Skin.fromJson(e as Map<String, dynamic>))
            .toList(),
        defaultSkins: (json['defaultSkins'] as List? ?? const [])
            .map((e) => DefaultSkin.fromJson(e as Map<String, dynamic>))
            .toList(),
        customSkins: (json['customSkins'] as List? ?? const [])
            .map((e) => CustomSkin.fromJson(e as Map<String, dynamic>))
            .toList(),
        transforms: (json['transforms'] as List? ?? const [])
            .map((e) => TransformSkin.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

class CosmeticItem {
  final String title;
  final String sc;
  final String img;

  const CosmeticItem({this.title = '', this.sc = '', this.img = ''});

  factory CosmeticItem.fromJson(Map<String, dynamic> json) => CosmeticItem(
        title: json['title'] as String? ?? '',
        sc: json['sc'] as String? ?? '',
        img: json['img'] as String? ?? '',
      );
}

enum CosmeticCategory {
  emotes('emote', 'Emotes'),
  trails('trail', 'Trails'),
  recalls('recall', 'Recalls'),
  eliminations('elimination', 'Eliminations'),
  respawns('respawn', 'Respawns');

  const CosmeticCategory(this.id, this.label);

  final String id;
  final String label;
}

class Favorite {
  final String heroName;
  final int heroId;
  final String skinName;
  final String skinImage;
  final String skinSc;

  const Favorite({
    this.heroName = '',
    this.heroId = 0,
    this.skinName = '',
    this.skinImage = '',
    this.skinSc = '',
  });

  factory Favorite.fromJson(Map<String, dynamic> json) => Favorite(
        heroName: json['heroName'] as String? ?? '',
        heroId: json['heroId'] as int? ?? 0,
        skinName: json['skinName'] as String? ?? '',
        skinImage: json['skinImage'] as String? ?? '',
        skinSc: json['skinSc'] as String? ?? '',
      );

  Map<String, dynamic> toJson() => {
        'heroName': heroName,
        'heroId': heroId,
        'skinName': skinName,
        'skinImage': skinImage,
        'skinSc': skinSc,
      };
}

class InjectedSkin {
  final String heroName;
  final int heroId;
  final String skinName;
  final String skinImage;
  final String skinSc;
  final List<String> files;
  final Map<String, dynamic> patch;
  final String cachedZip;

  /// The cosmetic's key for an Extras item, empty for a hero skin.
  final String extra;

  /// What a new install takes the place of.
  String get slot => extra.isEmpty ? 'h:$heroId' : 'x:$extra';

  Map<String, dynamic> get patchFiles =>
      patch['files'] as Map<String, dynamic>? ?? const {};

  const InjectedSkin({
    this.heroName = '',
    this.heroId = 0,
    this.skinName = '',
    this.skinImage = '',
    this.skinSc = '',
    this.files = const [],
    this.patch = const {},
    this.cachedZip = '',
    this.extra = '',
  });

  factory InjectedSkin.fromJson(Map<String, dynamic> json) => InjectedSkin(
        heroName: json['heroName'] as String? ?? '',
        heroId: json['heroId'] as int? ?? 0,
        skinName: json['skinName'] as String? ?? '',
        skinImage: json['skinImage'] as String? ?? '',
        skinSc: json['skinSc'] as String? ?? '',
        patch: json['patch'] as Map<String, dynamic>? ?? const {},
        cachedZip: json['cachedZip'] as String? ?? '',
        extra: json['extra'] as String? ?? '',
        // Older manifests stored {path, sha256} maps; accept both shapes.
        files: (json['files'] as List? ?? const [])
            .map((e) => e is String
                ? e
                : (e as Map<String, dynamic>)['path'] as String? ?? '')
            .where((e) => e.isNotEmpty)
            .toList(),
      );

  Map<String, dynamic> toJson() => {
        'heroName': heroName,
        'heroId': heroId,
        'skinName': skinName,
        'skinImage': skinImage,
        'skinSc': skinSc,
        'files': files,
        if (patch.isNotEmpty) 'patch': patch,
        if (cachedZip.isNotEmpty) 'cachedZip': cachedZip,
        if (extra.isNotEmpty) 'extra': extra,
      };
}

class History {
  final String heroName;
  final String skinName;
  final int timestamp;

  const History({
    this.heroName = '',
    this.skinName = '',
    this.timestamp = 0,
  });

  factory History.fromJson(Map<String, dynamic> json) => History(
        heroName: json['heroName'] as String? ?? '',
        skinName: json['skinName'] as String? ?? '',
        timestamp: json['timestamp'] as int? ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'heroName': heroName,
        'skinName': skinName,
        'timestamp': timestamp,
      };
}

class GameTarget {
  final String packageName;
  final String assetsDir;
  final String dataDir;

  const GameTarget({
    this.packageName = '',
    this.assetsDir = '',
    this.dataDir = '',
  });

  factory GameTarget.fromMap(Map<dynamic, dynamic> map) => GameTarget(
        packageName: map['packageName'] as String? ?? '',
        assetsDir: map['assetsDir'] as String? ?? '',
        dataDir: map['dataDir'] as String? ?? '',
      );
}
