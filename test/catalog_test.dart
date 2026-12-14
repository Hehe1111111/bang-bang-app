import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:bang_bang/api/catalog_api.dart';
import 'package:bang_bang/models/catalog.dart';
import 'package:bang_bang/models/models.dart';

void main() {
  final catalog = CatalogApi.decode(
      File('assets/catalog.json.gz').readAsBytesSync(), CatalogSource.bundled);

  test('bundled catalog parses completely', () {
    expect(catalog.heroes.length, greaterThan(120));
    expect(catalog.packages.length, greaterThan(1900));
    for (final c in CosmeticCategory.values) {
      expect(catalog.cosmetics[c], isNotEmpty, reason: c.label);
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
    final pinned = RegExp(r'^https://raw\.githubusercontent\.com/[^/]+/[^/]+/[0-9a-f]{40}/');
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
}
