import 'dart:io';

import 'package:bang_bang/api/catalog_api.dart';
import 'package:bang_bang/models/catalog.dart';
import 'package:bang_bang/models/models.dart';
import 'package:bang_bang/models/search.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final catalog = CatalogApi.decode(
      File('assets/catalog.json.gz').readAsBytesSync(), CatalogSource.bundled);
  final search = HeroSearch(catalog.heroes);
  List<String> names(String text) => [
        for (final hit in search.find(text).hits)
          hit.look?.title ?? hit.hero.heroInfo.name
      ];

  test('every hero is the first answer to its own name', () {
    for (final hero in catalog.heroes) {
      final name = hero.heroInfo.name;
      expect(names(name).first, name);
      expect(names(name.toUpperCase()).first, name);
    }
  });

  test('every skin is found by its own name', () {
    for (final hero in catalog.heroes) {
      for (final look in hero.looks) {
        final hits = search.find(look.title).hits;
        expect(hits.any((h) => h.hero == hero && h.look?.name == look.name),
            isTrue,
            reason: '${hero.heroInfo.name}: ${look.title}');
      }
    }
  });

  test('punctuation, spaces and accents do not matter', () {
    expect(names('change').first, "Chang'e");
    expect(names('x borg').first, 'X.Borg');
    expect(names('xborg').first, 'X.Borg');
    expect(names('yisunshin').first, names('yi sun-shin').first);
    expect(searchWords('Épée d\u2019Or!'), ['epee', 'dor']);
  });

  test('typing mistakes give the closest names, and only then', () {
    for (final (typed, name) in [
      ('gusoin', 'Gusion'),
      ('hayabsa', 'Hayabusa'),
      ('lancelott', 'Lancelot'),
    ]) {
      final found = search.find(typed);
      expect(found.close, isTrue, reason: typed);
      expect(found.hits.first.hero.heroInfo.name, name);
    }
    expect(search.find('gusion').close, isFalse);
    expect(search.find('zzzzqq').hits, isEmpty);
    expect(search.find('  ').hits, isEmpty);
  });

  test('types find skins, also together with a hero', () {
    final starlight = search.find('starlight').hits;
    expect(starlight.where((h) => h.look != null), isNotEmpty);
    expect(names('starlight skins'), names('starlight skin'));
    final hero = starlight.firstWhere((h) => h.look != null).hero;
    final both = search.find('${hero.heroInfo.name} starlight').hits;
    expect(both, isNotEmpty);
    expect(both.every((h) => h.hero == hero), isTrue);
  });

  test('extras are ranked the same way', () {
    const items = ['Super Recall', 'Recall', 'Fire Crown'];
    List<String> find(String text) => searchTitles(items, (t) => t, text);
    expect(find(''), items);
    expect(find('recall'), ['Recall', 'Super Recall']);
    expect(find('recal'), ['Recall', 'Super Recall']);
    expect(find('firecrown'), ['Fire Crown']);
    expect(find('fire crwon'), ['Fire Crown']);
    expect(find('nothing'), isEmpty);
  });

  test('looks carry the name they are saved under', () {
    const hero = HeroEntry(
      heroInfo: HeroInfo(id: 1, name: 'Alpha'),
      skins: [Skin(id: 5, name: 'Base')],
      defaultSkins: [DefaultSkin(skinInfo: 5, sc: 'link')],
      transforms: [TransformSkin(name: 'Base', stage: 'Stage 2', sc: 'form')],
    );
    expect(hero.looks.map((l) => (l.kind, l.title, l.sc)), [
      (LookKind.skin, 'Base', 'link'),
      (LookKind.transform, 'Base', 'form'),
    ]);
    expect(hero.looks.last.name, isNot('Base'));
  });
}
