import 'dart:math' as math;

import 'models.dart';

const _accents = {
  'á': 'a', 'à': 'a', 'â': 'a', 'ä': 'a', 'ã': 'a', 'å': 'a', //
  'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e', 'í': 'i', 'ì': 'i',
  'î': 'i', 'ï': 'i', 'ó': 'o', 'ò': 'o', 'ô': 'o', 'ö': 'o',
  'õ': 'o', 'ú': 'u', 'ù': 'u', 'û': 'u', 'ü': 'u', 'ñ': 'n', 'ç': 'c',
};

final _apostrophes = RegExp("['`\u2018\u2019]");
final _separators = RegExp(r'[\s!-/:-@\[-`{-~\u00b7\u2010-\u2015]+');

/// The words of [text] as search compares them: lower case, no accents, no
/// punctuation. "Chang'e" is `change`, "X.Borg" is `x borg`.
List<String> searchWords(String text) => text
    .toLowerCase()
    .replaceAll(_apostrophes, '')
    .split('')
    .map((c) => _accents[c] ?? c)
    .join()
    .split(_separators)
    .where((word) => word.isNotEmpty)
    .toList();

bool _allStart(List<String> words, List<String> query) =>
    query.every((token) => words.any((word) => word.startsWith(token)));

/// How well [words] answer [query]: 0 exact, 1 from the start, 2 from the
/// start of a word, 3 inside a word, null not at all. Spaces do not matter, so
/// "yisunshin" finds "Yi Sun-shin".
int? searchRank(List<String> words, List<String> query) {
  final wanted = query.join();
  for (var i = 0; i < words.length; i++) {
    final rest = words.sublist(i).join();
    if (i == 0 && rest == wanted) return 0;
    if (rest.startsWith(wanted)) return i == 0 ? 1 : 2;
  }
  if (_allStart(words, query)) return 2;
  final inside = query.every((token) =>
      token.length >= 3 && words.any((word) => word.contains(token)));
  return inside ? 3 : null;
}

/// Typing mistakes between [a] and [b]; swapped neighbours count as one.
int _mistakes(String a, String b) {
  var before = <int>[];
  var last = List.generate(b.length + 1, (j) => j);
  for (var i = 1; i <= a.length; i++) {
    final row = [i, ...List.filled(b.length, 0)];
    for (var j = 1; j <= b.length; j++) {
      final same = a[i - 1] == b[j - 1];
      row[j] = math.min(
          math.min(row[j - 1], last[j]) + 1, last[j - 1] + (same ? 0 : 1));
      if (i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1]) {
        row[j] = math.min(row[j], before[j - 2] + 1);
      }
    }
    before = last;
    last = row;
  }
  return last.last;
}

/// Mistakes in [query] against [words], also while it is still being typed.
/// Null when it is too far off or too short to tell.
int? _closeness(List<String> words, List<String> query) {
  final wanted = query.join();
  if (wanted.length < 4) return null;
  final limit = wanted.length >= 8 ? 2 : 1;
  int? best;
  for (final text in {words.join(), if (query.length == 1) ...words}) {
    if (text.length < wanted.length - limit) continue;
    final start = text.substring(0, math.min(text.length, wanted.length));
    final off = math.min(_mistakes(wanted, start), _mistakes(wanted, text));
    if (off <= limit && off < (best ?? limit + 1)) best = off;
  }
  return best;
}

/// A hero, or with [look] one of that hero's skins.
class SearchHit {
  final HeroEntry hero;
  final HeroLook? look;
  final int rank;

  const SearchHit(this.hero, this.look, this.rank);
}

typedef _IndexedLook = ({HeroLook look, List<String> name, List<String> all});

/// Finds heroes by name, role and lane, and skins by name and type.
class HeroSearch {
  final _heroes = <({
    HeroEntry hero,
    List<String> name,
    List<String> all,
    List<_IndexedLook> looks
  })>[];

  HeroSearch(List<HeroEntry> heroes) {
    for (final hero in heroes) {
      final info = hero.heroInfo;
      final name = searchWords(info.name);
      _heroes.add((
        hero: hero,
        name: name,
        all: [...name, ...searchWords('${info.role} ${info.lane}')],
        looks: [
          for (final look in hero.looks)
            (
              look: look,
              name: searchWords(look.title),
              all: searchWords('${look.title} ${look.type}'),
            )
        ],
      ));
    }
  }

  /// Best answers first. [close] means nothing matched as typed and these are
  /// the nearest names.
  ({List<SearchHit> hits, bool close}) find(String text) {
    final query = [
      for (final word in searchWords(text)) word == 'skins' ? 'skin' : word
    ];
    if (query.isEmpty) return (hits: const [], close: false);
    // Every type ends in "Skin", so that word alone says nothing.
    final byType = query.any((token) => !'skin'.startsWith(token));
    final hits = <SearchHit>[];
    for (final entry in _heroes) {
      final byName = searchRank(entry.name, query);
      if (byName != null) {
        hits.add(SearchHit(entry.hero, null, const [0, 1, 2, 7][byName]));
      } else if (_allStart(entry.all, query)) {
        hits.add(SearchHit(entry.hero, null, 8));
      }
      for (final item in entry.looks) {
        final rank = searchRank(item.name, query);
        if (rank != null) {
          hits.add(SearchHit(entry.hero, item.look, const [2, 3, 4, 7][rank]));
        } else if (byType && _allStart(item.all, query)) {
          hits.add(SearchHit(entry.hero, item.look, 6));
        } else if (query.length > 1 &&
            // "gusion collector": some words name the hero, some the skin.
            query.any((token) => _allStart(item.all, [token])) &&
            _allStart([...entry.name, ...item.all], query)) {
          hits.add(SearchHit(entry.hero, item.look, 5));
        }
      }
    }
    final close = hits.isEmpty;
    if (close) {
      for (final entry in _heroes) {
        final hero = _closeness(entry.name, query);
        if (hero != null) hits.add(SearchHit(entry.hero, null, hero));
        for (final item in entry.looks) {
          final skin = _closeness(item.name, query);
          if (skin != null) {
            hits.add(SearchHit(entry.hero, item.look, skin + 2));
          }
        }
      }
    }
    // Stable: equal ranks keep heroes before skins, and the catalog's order.
    final order = {for (final (i, hit) in hits.indexed) hit: i};
    hits.sort((a, b) {
      final rank = a.rank.compareTo(b.rank);
      if (rank != 0) return rank;
      final kind = (a.look == null ? 0 : 1).compareTo(b.look == null ? 0 : 1);
      return kind != 0 ? kind : order[a]!.compareTo(order[b]!);
    });
    return (hits: hits, close: close);
  }
}

/// [items] whose title answers [text], best first; the nearest titles when
/// none does.
List<T> searchTitles<T>(
    Iterable<T> items, String Function(T) title, String text) {
  final query = searchWords(text);
  if (query.isEmpty) return items.toList();
  for (final rate in [searchRank, _closeness]) {
    final found = [
      for (final (i, item) in items.indexed)
        if (rate(searchWords(title(item)), query) case final int rank)
          (rank: rank, order: i, item: item)
    ]..sort((a, b) =>
        a.rank != b.rank ? a.rank - b.rank : a.order.compareTo(b.order));
    if (found.isNotEmpty) return [for (final hit in found) hit.item];
  }
  return const [];
}
