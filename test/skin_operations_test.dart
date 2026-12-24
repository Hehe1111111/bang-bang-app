import 'dart:convert';
import 'dart:io';

import 'package:bang_bang/models/models.dart';
import 'package:bang_bang/state/app_state.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestPaths extends PathProviderPlatform {
  _TestPaths(this.path);
  final String path;
  @override
  Future<String?> getExternalStoragePath() async => path;
  @override
  Future<String?> getApplicationSupportPath() async => path;
}

const _atlas = 'UI/android/Atlas_Hero_Head.unity3d';
const _effect = 'Art/android/shared.effect';
const _packList = 'Art/android/Unity5Resource.ini';

String _packed(List<String> names) => [
      for (final name in names) ...['_', name, '2'],
      'x.mat',
      'x',
      '4',
      '',
    ].join('\r\n');

class _Files {
  final Directory directory;
  final installs = <String>[];
  final snapshots = <String>[];
  var offline = false;
  var failNextGameCopy = false;

  /// Whether each skin also ships its hero's model.
  var models = false;

  /// Game writes left before the app "dies" and none succeed any more.
  int? writesLeft;
  final asset = <String, String>{
    _atlas: 'original atlas',
    _effect: 'original effect',
  };
  _Files(this.directory);

  File file(String relative) => File('${directory.path}/$relative');

  File write(String absolute, String bytes) {
    final file = File(absolute);
    file.parent.createSync(recursive: true);
    return file..writeAsStringSync(bytes);
  }

  Future<Object?> engine(MethodCall call) async {
    final args = call.arguments as Map? ?? {};
    switch (call.method) {
      case 'findGame':
        return {'packageName': 'game', 'assetsDir': '${directory.path}/game'};
      case 'storageGranted':
        return true;
      case 'shizukuStatus':
        return ['bound', ''];
      case 'gameRunning':
        return false;
      case 'stopGame':
      case 'clearRepairMarkers':
        return true;
      case 'downloadFile':
        if (offline) return false;
        write(args['path'] as String, args['url'] as String);
        return true;
      case 'stageSkin':
        final skin = File(args['zip'] as String).readAsStringSync();
        final target = args['target'] as String;
        write('$target/$_effect', '$skin effect');
        // Extras are plain files: the effect, and for one of them the atlas.
        if (skin.startsWith('PK')) {
          final full = skin.contains('atlas');
          if (full) write('$target/$_atlas', '$skin atlas');
          return {
            'files': [_effect, if (full) _atlas]
          };
        }
        if (args['files'] != null) {
          return {
            'files': [_effect]
          };
        }
        installs.add(skin);
        write('$target/$skin.dat', skin);
        final model = 'Art/android/h/hero_${skin}_skin.unity3d';
        if (models) write('$target/$model', skin);
        return {
          'files': [_effect, '$skin.dat', if (models) model],
          'patch': jsonEncode({
            'v': 1,
            'files': {
              _atlas: [skin]
            },
          }),
        };
      case 'listZipEntries':
        final zip = File(args['path'] as String).readAsStringSync();
        return [
          [_effect, '$zip effect'.length],
        ];
      case 'patchAtlas':
        final original = File(args['original'] as String).readAsStringSync();
        final skins = (args['runs'] as List).expand((group) => group as List);
        write(args['output'] as String, [original, ...skins].join('+'));
        return true;
      case 'copyFiles':
        final src = (args['src'] as List).cast<String>();
        final dst = (args['dst'] as List).cast<String>();
        for (var i = 0; i < dst.length; i++) {
          if (dst[i].contains('/rollback/')) snapshots.add(src[i]);
        }
        if (failNextGameCopy && dst.any((p) => p.contains('/game/'))) {
          failNextGameCopy = false;
          for (var i = 0; i < src.length; i++) {
            write(dst[i], File(src[i]).readAsStringSync());
          }
          throw PlatformException(code: 'COPY', message: 'write interrupted');
        }
        if (writesLeft != null && dst.any((p) => p.contains('/game/'))) {
          for (var i = 0; i < src.length && writesLeft! > 0; i++) {
            write(dst[i], File(src[i]).readAsStringSync());
            writesLeft = writesLeft! - 1;
          }
          throw PlatformException(code: 'COPY', message: 'killed');
        }
        return [
          for (var i = 0; i < src.length; i++)
            if (File(src[i]).existsSync())
              write(dst[i], File(src[i]).readAsStringSync()).existsSync()
            else
              false,
        ];
      case 'fileFingerprints':
        return [
          for (final p in (args['paths'] as List).cast<String>())
            if (File(p).existsSync())
              '${File(p).lengthSync()}:${File(p).readAsStringSync()}'
            else
              null,
        ];
      case 'deleteFiles':
        for (final p in (args['paths'] as List).cast<String>()) {
          if (File(p).existsSync()) File(p).deleteSync();
        }
        return true;
      default:
        throw StateError(call.method);
    }
  }

  String live(String relative) => file('game/$relative').readAsStringSync();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const engine = MethodChannel('app.bangbang/engine');
  const lifecycle = MethodChannel('app.bangbang/lifecycle');
  final originalPaths = PathProviderPlatform.instance;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late _Files files;

  setUp(() async {
    files = _Files(await Directory.systemTemp.createTemp('bb-skin-test-'));
    for (final asset in files.asset.entries) {
      files.write(files.file('game/${asset.key}').path, asset.value);
    }
    messenger.setMockMethodCallHandler(engine, files.engine);
    PathProviderPlatform.instance = _TestPaths(files.directory.path);
    messenger.setMockMethodCallHandler(lifecycle, (_) async => null);
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(engine, null);
    PathProviderPlatform.instance = originalPaths;
    messenger.setMockMethodCallHandler(lifecycle, null);
    await files.directory.delete(recursive: true);
  });

  Future<AppState> stateWith(Map<String, Object> prefs) async {
    SharedPreferences.setMockInitialValues({
      'last_sync_catalog_v2': DateTime.now().millisecondsSinceEpoch,
      ...prefs,
    });
    final state = AppState();
    await state.init();
    while (state.loading) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    addTearDown(state.dispose);
    return state;
  }

  const a = Favorite(
      heroName: 'Alpha', heroId: 9001, skinName: 'Alpha skin', skinSc: 'alpha');
  const b = Favorite(
      heroName: 'Beta', heroId: 9002, skinName: 'Beta skin', skinSc: 'beta');
  const older = Favorite(
      heroName: 'Alpha', heroId: 9001, skinName: 'Older choice', skinSc: 'old');

  const emote = CosmeticItem(title: 'Emote', sc: 'PK-emote');
  const trail = CosmeticItem(title: 'Trail', sc: 'PK-trail');
  const banner = CosmeticItem(title: 'Banner', sc: 'PK-atlas');
  const kind = CosmeticCategory.emotes;

  test('reinstall keeps the original and restore rebuilds a shared atlas',
      () async {
    final state = await stateWith({});
    await state.injectSkin(a);
    await state.injectSkin(a);
    expect(files.file('bb_originals/$_atlas').readAsStringSync(),
        'original atlas');
    expect(files.file('bb_originals/$_effect').readAsStringSync(),
        'original effect');
    await state.injectSkin(b);
    expect(files.live(_atlas), 'original atlas+alpha+beta');
    expect(files.live(_effect), 'beta effect');
    await state.restoreSkin(b.heroId, b.skinName);
    expect(files.live(_atlas), 'original atlas+alpha',
        reason: state.operation.message);
    expect(files.live(_effect), 'alpha effect');
    expect(files.file('game/beta.dat').existsSync(), isFalse);
    await state.restoreSkin(a.heroId, a.skinName);
    expect(files.live(_atlas), 'original atlas');
    expect(files.live(_effect), 'original effect');
  });

  group('models inside the shared pack', () {
    const all = ['Hero_Alpha_skin', 'hero_beta_skin', 'hero_other_skin'];
    setUp(() {
      files.models = true;
      files.write(files.file('game/$_packList').path, _packed(all));
    });

    test('leave the list while installed and return on restore', () async {
      final state = await stateWith({});
      await state.injectSkin(a);
      expect(files.live(_packList), _packed(all.sublist(1)),
          reason: state.operation.message);
      await state.injectSkin(b);
      await state.injectSkin(b);
      expect(files.live(_packList), _packed(all.sublist(2)));
      expect(files.file('bb_originals/$_packList').readAsStringSync(),
          _packed(all));
      await state.restoreSkin(a.heroId, a.skinName);
      expect(files.live(_packList), _packed([all[0], all[2]]));
      await state.restoreSkin(b.heroId, b.skinName);
      expect(files.live(_packList), _packed(all));
      expect(files.file('bb_originals/$_packList').existsSync(), isFalse);
    });

    test('follow a list the game updated', () async {
      final state = await stateWith({});
      await state.injectSkin(a);
      final updated = [...all, 'hero_new_skin'];
      files.write(files.file('game/$_packList').path, _packed(updated));
      await state.injectSkin(b);
      expect(files.live(_packList), _packed(updated.sublist(2)));
      await state.restoreSkin(a.heroId, a.skinName);
      await state.restoreSkin(b.heroId, b.skinName);
      expect(files.live(_packList), _packed(updated));
    });

    test('stay on the list when their file is gone', () async {
      final state = await stateWith({});
      await state.injectSkin(a);
      files.file('game/Art/android/h/hero_alpha_skin.unity3d').deleteSync();
      await state.injectSkin(b);
      expect(files.live(_packList), _packed([all[0], all[2]]));
    });

    test('a failed install puts the list back', () async {
      final state = await stateWith({});
      files.failNextGameCopy = true;
      await state.injectSkin(a);
      expect(files.live(_packList), _packed(all));
    });

    test('no list is made when the game has none', () async {
      files.file('game/$_packList').deleteSync();
      final state = await stateWith({});
      await state.injectSkin(a);
      expect(files.live(_effect), 'alpha effect',
          reason: state.operation.message);
      expect(files.file('game/$_packList').existsSync(), isFalse);
    });

    test('other skins leave the list alone', () async {
      files.models = false;
      final state = await stateWith({});
      await state.injectSkin(a);
      expect(files.live(_packList), _packed(all));
      expect(files.file('bb_originals/$_packList').existsSync(), isFalse);
    });
  });

  test('an interrupted switch never saves a skin file as the original',
      () async {
    final state = await stateWith({});
    await state.injectSkin(a);
    // Dies after writing the new effect; the rollback cannot run either.
    files.writesLeft = 3;
    const next = Favorite(
        heroName: 'Alpha', heroId: 9001, skinName: 'Next', skinSc: 'next');
    await state.injectSkin(next);
    files.writesLeft = null;
    await state.injectSkin(next);
    expect(files.file('bb_originals/$_effect').readAsStringSync(),
        'original effect');
    await state.restoreSkin(next.heroId, next.skinName);
    expect(files.live(_effect), 'original effect',
        reason: state.operation.message);
    expect(files.live(_atlas), 'original atlas');
  });

  test('rollback reuses fresh originals and snapshots existing skin files',
      () async {
    final state = await stateWith({});
    await state.injectSkin(a);
    expect(files.snapshots, isEmpty);

    files.write(files.file('game/beta.dat').path, 'game beta data');
    files.failNextGameCopy = true;
    await state.injectSkin(b);

    expect(state.operation.message, contains('write interrupted'));
    expect(
        files.snapshots,
        unorderedEquals([
          files.file('game/$_atlas').path,
          files.file('game/$_effect').path,
        ]));
    expect(files.live(_atlas), 'original atlas+alpha');
    expect(files.live(_effect), 'alpha effect');
    expect(files.live('beta.dat'), 'game beta data');
  });

  for (final offline in [false, true]) {
    test('restore with the other package evicted, offline $offline', () async {
      final state = await stateWith({});
      await state.injectSkin(a);
      await state.injectSkin(b);
      Directory('${files.directory.path}/skin_cache')
          .deleteSync(recursive: true);
      files.offline = offline;
      await state.restoreSkin(b.heroId, b.skinName);
      expect(files.live(_effect), offline ? 'original effect' : 'alpha effect',
          reason: state.operation.message);
      expect(state.operation.message.contains('Reinstall it'), offline);
      expect(files.live(_atlas), 'original atlas+alpha');
    });
  }

  test('a file without backup is never taken for an original', () async {
    files.write(files.file('game/$_effect').path, 'old mod');
    final state = await stateWith({
      'injected_manifest': jsonEncode([
        {
          'heroId': a.heroId,
          'skinName': 'Legacy',
          'files': [
            {'path': _effect, 'sha256': 'x'}
          ],
        },
      ]),
    });
    const plain = Favorite(
        heroName: 'Alpha', heroId: 9001, skinName: 'Plain', skinSc: 'plain');
    await state.injectSkin(plain);
    await state.injectSkin(plain);
    expect(files.file('bb_originals/$_effect').existsSync(), isFalse);
    await state.restoreSkin(plain.heroId, plain.skinName);
    expect(state.operation.message, contains('had no backup'));
    expect(files.live(_atlas), 'original atlas');
    await state.injectSkin(a);
    expect(files.file('bb_originals/$_effect').existsSync(), isFalse);
  });

  test('a hero keeps every saved skin, and undo puts one back in place',
      () async {
    final state = await stateWith({
      'favorites': jsonEncode([older.toJson(), b.toJson()]),
    });
    List<String> names() => [for (final f in state.favorites) f.skinName];
    final all = [older.skinName, b.skinName, a.skinName];
    state.addFavorite(a);
    expect(names(), all);
    state.removeFavorite(older);
    expect(state.isFavorite(older.heroId, older.skinName), isFalse);
    state.addFavorite(older, at: 0);
    expect(names(), all);
  });

  test('install all keeps the skin a hero wears', () async {
    final state = await stateWith({
      'favorites': jsonEncode([a.toJson(), b.toJson(), older.toJson()]),
    });
    await state.injectSkin(a);
    expect([for (final f in state.batchFavorites({})) f.skinName],
        [a.skinName, b.skinName]);
    await state.injectAllFavorites();
    expect(state.isActiveSkin(a.heroId, a.skinName), isTrue);
    expect(state.isActiveSkin(b.heroId, b.skinName), isTrue);
  });

  test('advanced restore knows extras that only have a mark', () async {
    final first = await stateWith({});
    final item = first
        .cosmetics(kind)
        .firstWhere((c) => c.sc.isNotEmpty && c.title != 'Restore');
    final state = await stateWith({
      'injected_cosmetics': jsonEncode([
        {'key': AppState.cosmeticKey(kind, item.title)}
      ]),
    });
    expect(state.restoreTargetCount, 1);
  });

  test('an operation is known by its item and says how it ended', () async {
    final state = await stateWith({});
    final key = AppState.skinKey(a.heroId, a.skinName);
    final steps = <InstallStep>{};
    final parts = <double>[];
    state.addListener(() {
      final progress = state.operationFor(key).progress;
      if (progress?.step case final step?) {
        steps.add(step);
        parts.add(progress!.part);
      }
      expect(
          state.operationFor(AppState.skinKey(b.heroId, b.skinName)).progress,
          isNull);
    });
    await state.injectSkin(a);
    expect(steps, contains(InstallStep.applying));
    expect(parts, [...parts]..sort(), reason: 'progress never goes back');
    expect(state.operation.outcome, OpOutcome.done);
    expect(state.operationFor(key).finished, isTrue);
    files.failNextGameCopy = true;
    await state.injectSkin(b);
    expect(state.operation.outcome, OpOutcome.failed);
    expect(state.operationFor(key).finished, isFalse);
  });

  test('advanced restore covers skins and extras, also offline', () async {
    final state = await stateWith({});
    await state.injectSkin(a);
    await state.injectCosmetic(kind, trail);
    files.write(files.file('game/$_effect').path, 'repaired');
    files.offline = true;
    expect(state.restoreTargetCount, 2);
    await state.advancedRestore();
    expect(state.operation.outcome, OpOutcome.done,
        reason: state.operation.message);
    expect(files.live(_effect), 'PK-trail effect');
    expect(files.live(_atlas), 'original atlas+alpha');
  });

  test('selected, all and reinstall-all preserve the last saved choice',
      () async {
    final state = await stateWith({
      'favorites': jsonEncode([older.toJson(), a.toJson(), b.toJson()]),
    });
    await state.injectAllFavorites(selected: {state.favorites.last});
    expect(files.installs, ['beta']);
    await state.injectAllFavorites();
    expect(files.installs, ['beta', 'alpha']);
    await state.injectAllFavorites();
    expect(files.installs, ['beta', 'alpha', 'alpha', 'beta']);
    expect(state.operation.message, startsWith('Reinstalled 2'));
  });

  test('an installed skin with a fixed package is offered and updated',
      () async {
    final first = await stateWith({});
    final hero = first.heroes.firstWhere((h) => h.defaultSkins
        .any((d) => (first.packageFor(d.sc)?.blobSha ?? '').length >= 8));
    final link = hero.defaultSkins
        .firstWhere((d) => (first.packageFor(d.sc)?.blobSha ?? '').length >= 8);
    final skin = hero.skins.firstWhere((s) => s.id == link.skinInfo);
    final id = hero.heroInfo.id;
    final fav = Favorite(
        heroName: hero.heroInfo.name,
        heroId: id,
        skinName: skin.name,
        skinSc: link.sc);
    final state = await stateWith({
      'favorites': jsonEncode([fav.toJson()]),
      'injected_manifest': jsonEncode([
        {
          'heroName': fav.heroName,
          'heroId': id,
          'skinName': fav.skinName,
          'skinSc': 'an older link',
          'files': [_effect],
          'cachedZip': 'old-00000000.zip',
        },
        {
          'heroName': 'Alpha',
          'heroId': 9001,
          'skinName': 'Not in the list',
          'files': <String>[],
          'cachedZip': 'alpha.zip',
        },
      ]),
    });
    expect(state.outdatedSkins.map((f) => f.skinName), [fav.skinName]);
    expect(state.isOutdatedSkin(id, fav.skinName), isTrue);
    await state.updateInstalledSkins();
    expect(state.operation.message, startsWith('Updated 1'));
    expect(state.outdatedSkins, isEmpty);
    expect(state.isActiveSkin(id, fav.skinName), isTrue);
  });

  String saved(String relative) =>
      files.file('bb_originals/$relative').readAsStringSync();

  test('an extra is never taken for a game update', () async {
    final state = await stateWith({});
    await state.injectSkin(a);
    await state.injectCosmetic(kind, emote);
    await state.injectSkin(a);
    expect(saved(_effect), 'original effect');
    await state.restoreCosmetic(kind, emote);
    await state.restoreSkin(a.heroId, a.skinName);
    expect(files.live(_effect), 'original effect',
        reason: state.operation.message);
    expect(files.live(_atlas), 'original atlas');
  });

  test('skins and extras leave the last one left, in any order', () async {
    final state = await stateWith({});
    final items = <String,
        ({Future<void> Function() add, Future<void> Function() remove})>{
      'alpha effect': (
        add: () => state.injectSkin(a),
        remove: () => state.restoreSkin(a.heroId, a.skinName),
      ),
      'PK-emote effect': (
        add: () => state.injectCosmetic(kind, emote),
        remove: () => state.restoreCosmetic(kind, emote),
      ),
      'PK-trail effect': (
        add: () => state.injectCosmetic(kind, trail),
        remove: () => state.restoreCosmetic(kind, trail),
      ),
    };
    List<List<String>> orders(List<String> all) => all.isEmpty
        ? [[]]
        : [
            for (final first in all)
              for (final rest in orders([...all]..remove(first)))
                [first, ...rest],
          ];
    for (final added in orders(items.keys.toList())) {
      for (final removed in orders(items.keys.toList())) {
        for (final name in added) {
          await items[name]!.add();
          expect(files.live(_effect), name, reason: '$added');
        }
        final left = [...added];
        for (final name in removed) {
          await items[name]!.remove();
          left.remove(name);
          expect(
              files.live(_effect), left.isEmpty ? 'original effect' : left.last,
              reason: '$added minus $removed: ${state.operation.message}');
        }
        expect(files.live(_atlas), 'original atlas');
      }
    }
  });

  test('a game update under a skin and an extra becomes the original',
      () async {
    final state = await stateWith({});
    await state.injectSkin(a);
    files.write(files.file('game/$_effect').path, 'updated effect');
    await state.injectCosmetic(kind, emote);
    expect(saved(_effect), 'updated effect');
    await state.restoreCosmetic(kind, emote);
    expect(files.live(_effect), 'alpha effect');
    await state.restoreSkin(a.heroId, a.skinName);
    expect(files.live(_effect), 'updated effect');
  });

  for (final skinFirst in [true, false]) {
    test('a whole atlas and a patched one combine, skin first $skinFirst',
        () async {
      final state = await stateWith({});
      if (skinFirst) await state.injectSkin(a);
      await state.injectCosmetic(kind, banner);
      if (!skinFirst) await state.injectSkin(a);
      expect(files.live(_atlas), 'PK-atlas atlas+alpha',
          reason: state.operation.message);
      if (skinFirst) {
        await state.restoreSkin(a.heroId, a.skinName);
        expect(files.live(_atlas), 'PK-atlas atlas');
        await state.restoreCosmetic(kind, banner);
      } else {
        await state.restoreCosmetic(kind, banner);
        expect(files.live(_atlas), 'original atlas+alpha');
        await state.restoreSkin(a.heroId, a.skinName);
      }
      expect(files.live(_atlas), 'original atlas');
      expect(files.live(_effect), 'original effect');
    });
  }

  test('an extra from 1.0.3 is not mistaken for an update', () async {
    // 1.0.3 wrote extras straight over the skin, outside the index.
    files.write(files.file('game/$_effect').path, 'PK-emote effect');
    files.write(files.file('bb_originals/$_effect').path, 'original effect');
    files.write(
        files.file('bb_originals/index.json').path,
        jsonEncode({
          'orig': [_effect],
          'written': {_effect: '12:alpha effect'},
        }));
    files.write(files.file('skin_cache/emote_Emote.zip').path, 'PK-emote');
    final state = await stateWith({
      'injected_cosmetics': jsonEncode([
        {'key': 'emote|Emote'}
      ]),
      'injected_manifest': jsonEncode([
        {
          ...a.toJson(),
          'files': [_effect]
        },
      ]),
    });
    await state.injectSkin(a);
    expect(saved(_effect), 'original effect', reason: state.operation.message);
    await state.restoreSkin(a.heroId, a.skinName);
    await state.restoreCosmetic(kind, emote);
    expect(files.live(_effect), 'original effect',
        reason: state.operation.message);
  });

  test('a 1.0.3 extra under a skin stays under it', () async {
    files.write(files.file('game/$_effect').path, 'alpha effect');
    files.write(files.file('bb_originals/$_effect').path, 'original effect');
    files.write(
        files.file('bb_originals/index.json').path,
        jsonEncode({
          'orig': [_effect],
          'written': {_effect: '12:alpha effect'},
        }));
    files.write(files.file('skin_cache/emote_Emote.zip').path, 'PK-emote');
    final state = await stateWith({
      'injected_cosmetics': jsonEncode([
        {'key': 'emote|Emote'}
      ]),
      'injected_manifest': jsonEncode([
        {
          ...a.toJson(),
          'files': [_effect]
        },
      ]),
    });
    await state.restoreCosmetic(kind, emote);
    expect(state.isCosmeticInjected(kind, emote.title), isFalse,
        reason: state.operation.message);
    expect(files.live(_effect), 'alpha effect');
    await state.restoreSkin(a.heroId, a.skinName);
    expect(files.live(_effect), 'original effect');
  });

  test('a killed first install is cleaned up on the next start', () async {
    final first = await stateWith({});
    // Dies after the first game write; the rollback cannot run either.
    files.writesLeft = 1;
    await first.injectSkin(a);
    files.writesLeft = null;
    expect(files.live(_effect), 'alpha effect');
    final state = await stateWith({});
    while (files.live(_effect) != 'original effect') {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    while (state.operation.running) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(files.live(_atlas), 'original atlas');
    expect(files.file('game/alpha.dat').existsSync(), isFalse);
  }, timeout: const Timeout(Duration(seconds: 20)));

  for (final hasFileList in [false, true]) {
    test('legacy restore with ${hasFileList ? 'map entries' : 'cached ZIP'}',
        () async {
      files.write(files.file('game/$_effect').path, 'old mod');
      files.write(files.file('bb_originals/$_effect').path, 'original effect');
      files.write(
          files.file('bb_originals/index.json').path,
          jsonEncode({
            'orig': [_effect]
          }));
      files.write(files.file('skin_cache/legacy.zip').path, 'alpha');
      final state = await stateWith({
        'injected_manifest': jsonEncode([
          {
            'heroId': a.heroId,
            'skinName': a.skinName,
            'heroName': a.heroName,
            'skinSc': a.skinSc,
            'cachedZip': 'legacy.zip',
            if (hasFileList)
              'files': [
                {'path': _effect, 'sha256': 'legacy'}
              ],
          },
        ]),
        'injected_cosmetics': jsonEncode([
          {'key': 'newly|Old mark'}
        ]),
      });
      expect(state.isActiveSkin(a.heroId, a.skinName), isTrue);
      await state.restoreSkin(a.heroId, a.skinName);
      expect(files.live(_effect), 'original effect',
          reason: state.operation.message);
      expect(state.isActiveSkin(a.heroId, a.skinName), isFalse);
    });
  }
}
