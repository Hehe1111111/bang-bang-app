import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:bang_bang/api/catalog_api.dart';
import 'package:bang_bang/models/catalog.dart';
import 'package:bang_bang/models/models.dart';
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

  test('Dori uses bundled base art with an older cached catalog', () async {
    final cached = CatalogApi.decode(bundled, CatalogSource.library);
    final dori = cached.heroes.singleWhere((h) => h.heroInfo.id == 134);
    final base = dori.skins.singleWhere((skin) => skin.id == 1);
    final skin = dori.skins.singleWhere((skin) => skin.id == 2);

    expect(dori.heroInfo.name, 'Dori');
    expect(base.name, 'Shepherd of Smiles');
    expect(skin.name, 'Seabreeze Whimsy');
    expect(skin.image, endsWith('/dori_01.jpg'));
    expect(dori.defaultSkins.single.skinInfo, skin.id);
    expect(heroArtwork(dori), 'assets/dori_00.jpg');
    expect(heroArtAspect(dori), 0.5);
    expect((await rootBundle.load(heroArtwork(dori))).lengthInBytes,
        greaterThan(0));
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

  test('only a missing v2 catalog falls back, with an isolated cache',
      () async {
    final directory = await Directory.systemTemp.createTemp('catalog-v2-test-');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    messenger.setMockMethodCallHandler(channel, (_) async => directory.path);
    addTearDown(() async {
      messenger.setMockMethodCallHandler(channel, null);
      await directory.delete(recursive: true);
    });

    File cached(String name) => File('${directory.path}/$name');
    await cached('catalog.json.gz').writeAsBytes(bundled);
    expect((await CatalogApi.load()).source, CatalogSource.bundled);

    final requests = <String>[];
    var status = 503;
    final mock = MockClient((request) async {
      requests.add(request.url.path);
      return request.url.path.endsWith('catalog-v2.json.gz')
          ? http.Response('', status)
          : http.Response.bytes(bundled, 200);
    });
    Future<Catalog> sync() => http.runWithClient(
        () => CatalogApi.sync(null, CatalogApi.defaultSource), () => mock);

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

    final modern = gzip.encode(utf8.encode(jsonEncode({
      'schema': 1,
      'generated': '2000-01-01T00:00:00Z',
      'heroes': [],
      'lists': {},
      'packages': {
        for (var i = 0; i < 1010; i++)
          'https://github.com/Hehe1111111/bang-bang/releases/download/skins-${i % 3 + 1}/skin-$i.zip':
              {'size': 1},
      },
    })));
    await cached('catalog-v2.json.gz').writeAsString('damaged cache');
    final fetched = await http.runWithClient(
      () => CatalogApi.sync(catalog.generated, CatalogApi.defaultSource),
      () => MockClient((request) async => http.Response.bytes(modern, 200)),
    );
    expect(fetched.packages, hasLength(1010));
    expect((await CatalogApi.load()).packages, hasLength(1010));
  });
}
