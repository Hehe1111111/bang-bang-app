import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show decodeImageFromList;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:bang_bang/api/catalog_api.dart';
import 'package:bang_bang/models/catalog.dart';
import 'package:bang_bang/models/models.dart';
import 'package:bang_bang/widgets/app_image.dart';
import 'package:bang_bang/widgets/common.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final bundled = File('assets/catalog.json.gz').readAsBytesSync();
  final catalog = CatalogApi.decode(bundled, CatalogSource.bundled);

  test('bundled catalog parses completely', () {
    expect(catalog.heroes.length, greaterThan(120));
    expect(catalog.packages.length, greaterThan(1400));
    for (final c in CosmeticCategory.values) {
      if (c == CosmeticCategory.newlyAdded) {
        expect(catalog.cosmetics[c], isNull);
      } else {
        expect(catalog.cosmetics[c], isNotEmpty, reason: c.label);
      }
    }
  });

  test('Dori has splash art, and bundled art for an older cached catalog',
      () async {
    final dori = catalog.heroes.singleWhere((h) => h.heroInfo.id == 134);
    expect(dori.heroInfo.name, 'Dori');
    expect(isUsableImageUrl(heroArtwork(dori)), isTrue);
    expect(heroArtAspect(dori), 16 / 9);
    expect(dori.heroInfo.lane, isNotEmpty);
    expect(dori.skill.skillInfo, hasLength(4));

    const old = HeroEntry(heroInfo: HeroInfo(id: 134, name: 'Dori'));
    expect(heroArtwork(old), 'assets/dori_00.jpg');
    // The game card is 240x390; a 256x512 copy of it looks stretched.
    expect(heroArtAspect(old), 240 / 390);
    final image = await decodeImageFromList(
        (await rootBundle.load(heroArtwork(old))).buffer.asUint8List());
    expect(image.width / image.height, closeTo(240 / 390, 0.005));
  });

  test('no hero lists a skin or a package twice', () {
    for (final hero in catalog.heroes) {
      final name = hero.heroInfo.name;
      final names = [
        for (final s in hero.skins)
          s.name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '')
      ];
      expect(names.toSet().length, names.length, reason: '$name names');
      expect(hero.skins.map((s) => s.id).toSet().length, hero.skins.length,
          reason: '$name ids');
      final links = hero.defaultSkins.map((d) => d.sc).where((l) => l != '');
      expect(links.toSet().length, links.length, reason: '$name packages');
      final ids = hero.skins.map((s) => s.id).toSet();
      expect(hero.defaultSkins.every((d) => ids.contains(d.skinInfo)), isTrue,
          reason: '$name links a removed skin');
    }
  });

  test('every hero has believable base stats', () {
    for (final hero in catalog.heroes) {
      final b = hero.heroInfo.baseStats;
      final name = hero.heroInfo.name;
      void within(String value, num min, num max, String stat) {
        final n = num.tryParse(value);
        expect(n != null && n >= min && n <= max, isTrue,
            reason: '$name $stat is "$value"');
      }

      within(b.hp, 800, 3500, 'HP');
      within(b.hpRegen, 1, 30, 'HP per second');
      within(b.physicalAttack, 80, 160, 'attack');
      within(b.physicalDefense, 8, 40, 'defense');
      within(b.movementSpeed, 200, 300, 'speed');
      // Heroes on energy or without a resource show no mana.
      if (b.mana.isNotEmpty) {
        within(b.mana, 300, 1500, 'mana');
        within(b.manaRegen, 1, 15, 'mana per second');
      }
    }
  });

  test('transformed forms point at a listed skin and an indexed package', () {
    for (final hero in catalog.heroes) {
      for (final form in hero.transforms) {
        expect(hero.skins.any((s) => s.id == form.base), isTrue,
            reason: form.label);
        expect(catalog.packages[form.sc]?.blobSha.length, 40,
            reason: form.label);
        expect(hero.skins.any((s) => s.name == form.label), isFalse,
            reason: form.label);
      }
    }
    final parsed = HeroEntry.fromJson({
      'transforms': [
        {'name': 'Codename - Storm', 'stage': 'Final form', 'base': 3, 'sc': 'x'}
      ],
    }).transforms.single;
    expect(parsed.label, 'Codename - Storm · Final form');
    expect(parsed.base, 3);
  });

  test('sorts catalog heroes case-insensitively with optional fields absent',
      () {
    final model = Catalog.fromJson({
      'schema': 1,
      'generated': '2026-01-01T00:00:00Z',
      'heroes': [
        for (final name in ['Yin', 'Aamon', 'Hirara', 'dori'])
          {
            'heroInfo': {'name': name}
          },
      ],
      'lists': <String, dynamic>{},
      'packages': <String, dynamic>{},
    }, CatalogSource.library);
    expect(model.heroes.map((h) => h.heroInfo.name),
        ['Aamon', 'dori', 'Hirara', 'Yin']);
    for (final hero in model.heroes) {
      expect(hero.skins, isEmpty);
      expect(hero.heroInfo.role, isEmpty);
      expect(hero.heroInfo.lane, isEmpty);
      expect(hero.heroInfo.baseStats.hp, isEmpty);
      expect(hero.heroInfo.quote, isEmpty);
    }
  });

  test('every link is pinned, indexed and independent of the old server', () {
    final links = <String>[
      for (final h in catalog.heroes) ...[
        for (final d in h.defaultSkins) d.sc,
        for (final g in h.skinToSkin)
          for (final s in g) s.sc,
        for (final f in h.transforms) f.sc,
      ],
      for (final l in catalog.cosmetics.values)
        for (final c in l) c.sc,
    ].where((l) => l.isNotEmpty);
    // Other people's files are pinned to a commit, our own come from the skins
    // releases. Both are checked against the blob id.
    final pinned = RegExp(
        r'^https://(raw\.githubusercontent\.com/[^/]+/[^/]+/[0-9a-f]{40}/'
        r'|github\.com/Hehe1111111/bang-bang/releases/download/(skins-\d|dumps)/)');
    for (final l in links) {
      expect(pinned.hasMatch(l), isTrue, reason: l);
      final p = catalog.packages[l];
      expect(p, isNotNull, reason: l);
      expect(p!.blobSha.length, 40);
      expect(p.available, isTrue);
      for (final a in p.alt) {
        expect(pinned.hasMatch(a), isTrue, reason: a);
      }
    }
  });

  test('the list address takes a repo, its page or an https link only', () {
    final repo = CatalogApi.urlsFor(CatalogApi.defaultSource);
    expect(repo, hasLength(2));
    expect(
        repo.every((url) => url.endsWith('/dist/catalog-v2.json.gz')), isTrue);
    expect(CatalogApi.urlsFor(' https://github.com/Hehe1111111/bang-bang/ '),
        repo);
    expect(CatalogApi.urlsFor('https://example.com/list.json.gz'),
        ['https://example.com/list.json.gz']);
    for (final bad in ['', 'nonsense', 'http://example.com/a', 'a/b/c']) {
      expect(CatalogApi.urlsFor(bad), isEmpty, reason: bad);
    }
  });

  Future<Directory> mockCache() async {
    final directory = await Directory.systemTemp.createTemp('catalog-v2-test-');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    messenger.setMockMethodCallHandler(channel, (_) async => directory.path);
    addTearDown(() async {
      messenger.setMockMethodCallHandler(channel, null);
      await directory.delete(recursive: true);
    });
    return directory;
  }

  List<int> catalogBytes(DateTime generated, {int packages = 0}) =>
      gzip.encode(utf8.encode(jsonEncode({
        'schema': 1,
        'generated': generated.toIso8601String(),
        'heroes': [],
        'lists': {},
        'packages': {
          for (var i = 0; i < packages; i++)
            'https://github.com/Hehe1111111/bang-bang/releases/download/skins-${i % 3 + 1}/skin-$i.zip':
                {'size': 1},
        },
      })));

  test('an APK upgrade supersedes an older default catalog cache', () async {
    final directory = await mockCache();
    final cache = File('${directory.path}/catalog-v2.json.gz');
    final older = catalog.generated.subtract(const Duration(days: 1));
    final newer = catalog.generated.add(const Duration(days: 1));
    await cache.writeAsBytes(catalogBytes(older));

    expect((await CatalogApi.load()).source, CatalogSource.bundled);
    expect(
        (await CatalogApi.load(source: 'someone/skin-list')).generated, older);

    await cache.writeAsBytes(catalogBytes(newer));
    expect((await CatalogApi.load()).generated, newer);
  });

  test('a stale default CDN response cannot overwrite the bundled v2', () async {
    final directory = await mockCache();
    final cache = File('${directory.path}/catalog-v2.json.gz');
    final older = catalog.generated.subtract(const Duration(days: 2));
    final cached = catalogBytes(older);
    await cache.writeAsBytes(cached);

    final stale = catalogBytes(older.add(const Duration(days: 1)));
    final synced = await http.runWithClient(
      () => CatalogApi.sync(catalog.generated, CatalogApi.defaultSource),
      () => MockClient((request) async => request.url.host == 'cdn.jsdelivr.net'
          ? http.Response.bytes(stale, 200)
          : http.Response('', 503)),
    );
    expect(synced.source, CatalogSource.bundled);
    expect(synced.generated, catalog.generated);
    expect(await cache.readAsBytes(), orderedEquals(cached));
  });

  test('default v2 supersedes a newer v1 fallback above the bundle floor',
      () async {
    final directory = await mockCache();
    final modern = catalog.generated.add(const Duration(days: 1));
    final fallback = catalog.generated.add(const Duration(days: 2));
    await File('${directory.path}/catalog-v1-fallback.json.gz')
        .writeAsBytes(catalogBytes(fallback));
    expect((await CatalogApi.load()).generated, fallback);

    final synced = await http.runWithClient(
      () => CatalogApi.sync(fallback, CatalogApi.defaultSource),
      () => MockClient(
          (_) async => http.Response.bytes(catalogBytes(modern), 200)),
    );
    expect(synced.generated, modern);
    expect((await CatalogApi.load()).generated, modern);
  });

  test('only a missing v2 catalog falls back, with an isolated cache',
      () async {
    final directory = await mockCache();
    const source = 'someone/skin-list';

    File cached(String name) => File('${directory.path}/$name');
    await cached('catalog.json.gz').writeAsBytes(bundled);
    expect(
        (await CatalogApi.load(source: source)).source, CatalogSource.bundled);

    final requests = <String>[];
    var status = 503;
    final mock = MockClient((request) async {
      requests.add(request.url.path);
      return request.url.path.endsWith('catalog-v2.json.gz')
          ? http.Response('', status)
          : http.Response.bytes(bundled, 200);
    });
    Future<Catalog> sync() => http.runWithClient(
        () => CatalogApi.sync(null, source), () => mock);

    await expectLater(sync(), throwsA(contains('503')));
    expect(requests, everyElement(endsWith('catalog-v2.json.gz')));
    requests.clear();
    status = 404;
    expect((await sync()).source, CatalogSource.library);
    expect(requests.map((path) => path.split('/').last), [
      'catalog-v2.json.gz',
      'catalog-v2.json.gz',
      'catalog.json.gz',
    ]);
    expect(await cached('catalog-v1-fallback.json.gz').exists(), isTrue);
    expect(await cached('catalog-v2.json.gz').exists(), isFalse);

    final modern = catalogBytes(DateTime.utc(2000), packages: 1010);
    await cached('catalog-v2.json.gz').writeAsString('damaged cache');
    final fetched = await http.runWithClient(
      () => CatalogApi.sync(catalog.generated, source),
      () => MockClient((request) async => http.Response.bytes(modern, 200)),
    );
    expect(fetched.packages, hasLength(1010));
    expect((await CatalogApi.load(source: source)).packages, hasLength(1010));
  });
}
