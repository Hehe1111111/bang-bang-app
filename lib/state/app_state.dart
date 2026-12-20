import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/catalog_api.dart';
import '../models/catalog.dart';
import '../models/models.dart';
import '../services/engine_service.dart';

class OperationState {
  final bool running;
  final String message;
  final int done;
  final int total;
  final int step;
  final int stepTotal;
  final String stepLabel;
  final String activeKey;

  const OperationState({
    this.running = false,
    this.message = '',
    this.done = 0,
    this.total = 0,
    this.step = 0,
    this.stepTotal = 0,
    this.stepLabel = '',
    this.activeKey = '',
  });

  double get stepFraction =>
      stepTotal <= 0 ? 0 : (step / stepTotal).clamp(0.0, 1.0);

  double get overallFraction {
    if (total <= 0) return stepFraction;
    return ((done + stepFraction) / total).clamp(0.0, 1.0);
  }

  OperationState copyWith({
    bool? running,
    String? message,
    int? done,
    int? total,
    int? step,
    int? stepTotal,
    String? stepLabel,
    String? activeKey,
  }) =>
      OperationState(
        running: running ?? this.running,
        message: message ?? this.message,
        done: done ?? this.done,
        total: total ?? this.total,
        step: step ?? this.step,
        stepTotal: stepTotal ?? this.stepTotal,
        stepLabel: stepLabel ?? this.stepLabel,
        activeKey: activeKey ?? this.activeKey,
      );
}

/// The user chose not to close the game, so nothing was changed.
class _Cancelled implements Exception {
  const _Cancelled();
}

class AppState extends ChangeNotifier {
  static const _syncEvery = Duration(hours: 12);
  static const _maxCacheBytes = 1500 * 1024 * 1024;

  /// Asks before the running game is closed. Set by the UI.
  Future<bool> Function()? confirmCloseGame;

  /// The answer for the current operation, so a batch asks only once.
  bool? _closeAnswer;

  int _cacheBytes = 0;
  int get cacheBytes => _cacheBytes;

  Catalog? _catalog;
  bool _syncing = false;
  String _shizukuDetail = '';
  bool _loading = true;
  String? _loadError;

  List<Favorite> _favorites = [];
  List<InjectedSkin> _manifest = [];
  List<History> _history = [];
  Set<String> _injectedCosmetics = {};

  OperationState _operation = const OperationState();
  OperationState get operation => _operation;

  GameTarget? _game;
  bool _storageGranted = false;
  String _shizukuState = 'waiting';

  StreamSubscription<String>? _resumeSub;

  Completer<void>? _opLock;

  List<HeroEntry> get heroes => _catalog?.heroes ?? const [];

  /// Null until the first load finishes.
  Catalog? get catalog => _catalog;
  bool get syncing => _syncing;

  /// Library facts about a package link, or null when it is not indexed.
  PackageInfo? packageFor(String sc) => _catalog?.packages[sc];
  bool get loading => _loading;
  String? get loadError => _loadError;
  List<Favorite> get favorites => _favorites;
  int get restoreTargetCount => _restoreTargets().length;
  GameTarget? get game => _game;
  bool get storageGranted => _storageGranted;

  /// unavailable | no_permission | idle | failed | bound
  String get shizukuState => _shizukuState;

  /// One-line human readable reason for [shizukuState].
  String get shizukuDetail => _shizukuDetail;
  bool get shizukuReady => _shizukuState == 'bound';

  List<CosmeticItem> cosmetics(CosmeticCategory category) =>
      _catalog?.cosmetics[category] ?? const [];

  bool isCosmeticInjected(CosmeticCategory category, String title) =>
      _injectedCosmetics.contains(_cosmeticKey(category, title));

  bool get isReady {
    if (_game == null || !_storageGranted) return false;
    if (_needsShizuku && !shizukuReady) return false;
    return true;
  }

  bool get _needsShizuku => Platform.isAndroid;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _loadFromPrefs(prefs);
    notifyListeners();

    unawaited(_loadCatalog().then((_) => _autoSync()));
    await refreshEnv();
    unawaited(cleanupCache());

    _resumeSub = EngineService.onResume.listen((_) {
      refreshEnv();
      _autoSync();
    });
  }

  @override
  void dispose() {
    _resumeSub?.cancel();
    super.dispose();
  }

  String _listSource = CatalogApi.defaultSource;

  /// Where the skin list comes from. Changing it lets the app follow the list
  /// to a new home without an app update.
  String get listSource => _listSource;

  /// Returns an error message, or null when the new address works. An address
  /// that does not work is not kept. Empty means the default.
  Future<String?> setListSource(String value) async {
    if (_syncing) return 'A sync is already running';
    final next = value.trim().isEmpty ? CatalogApi.defaultSource : value.trim();
    if (CatalogApi.urlsFor(next).isEmpty) {
      return 'Enter owner/name or an https link';
    }
    final before = _listSource;
    _listSource = next;
    final error = await reloadCatalog();
    if (error != null) {
      _listSource = before;
      notifyListeners();
      return error;
    }
    final prefs = await SharedPreferences.getInstance();
    if (next == CatalogApi.defaultSource) {
      await prefs.remove('list_source');
    } else {
      await prefs.setString('list_source', next);
    }
    return null;
  }

  void _loadFromPrefs(SharedPreferences prefs) {
    _listSource = prefs.getString('list_source') ?? CatalogApi.defaultSource;
    _favorites = _decodeList(prefs.getString('favorites'))
        .map((e) => Favorite.fromJson(e))
        .toList();
    _manifest = _decodeList(prefs.getString('injected_manifest'))
        .map((e) => InjectedSkin.fromJson(e))
        .toList();
    _history = _decodeList(prefs.getString('history'))
        .map((e) => History.fromJson(e))
        .toList();
    _injectedCosmetics = _decodeList(prefs.getString('injected_cosmetics'))
        .map((e) => e['key'] as String? ?? '')
        .where((k) => k.isNotEmpty)
        .toSet();
  }

  List<Map<String, dynamic>> _decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
    } catch (_) {
      return [];
    }
  }

  Future<void> refreshEnv() async {
    _game = await EngineService.findGame();
    _storageGranted = await EngineService.storageGranted();
    final status = await EngineService.shizukuStatus();
    _shizukuState = status.state;
    _shizukuDetail = status.detail;
    notifyListeners();
  }

  Future<void> requestShizukuPermission() async {
    await EngineService.requestShizukuPermission();
    await refreshEnv();
  }

  Future<void> bindShizuku() async {
    await EngineService.bindShizuku();
    await refreshEnv();
  }

  Future<void> openShizuku() => EngineService.openShizuku();

  Future<void> grantStorage() async {
    await EngineService.openStorageSettings();
  }

  void dismissOperation() {
    if (!_operation.running) {
      _operation = const OperationState();
      notifyListeners();
    }
  }

  Future<void> _loadCatalog() async {
    _loading = true;
    _loadError = null;
    notifyListeners();
    try {
      _catalog = await CatalogApi.load();
    } catch (e) {
      _loadError = _msg(e);
    }
    _loading = false;
    notifyListeners();
  }

  /// Keeps the catalog current without any action from the user.
  /// Failures stay silent: what is installed keeps working offline.
  Future<void> _autoSync() async {
    if (_syncing || _operation.running) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final last = prefs.getInt('last_sync_catalog_v2') ?? 0;
      final now = DateTime.now().millisecondsSinceEpoch;
      if ((now - last).abs() < _syncEvery.inMilliseconds) return;
      if (await reloadCatalog() == null) await prefs.setInt('last_sync_catalog_v2', now);
    } catch (_) {}
  }

  bool get canOpenGame => _game != null;

  Future<void> openGame() async {
    await EngineService.openGame();
  }

  /// Asks up front when the game is open. False means: change nothing.
  Future<bool> _mayCloseGame() async {
    if (_closeAnswer != null) return _closeAnswer!;
    if (!await EngineService.gameRunning()) return true;
    return _closeAnswer = await confirmCloseGame?.call() ?? false;
  }

  /// Closes the game right before its files change. Files it has loaded must
  /// not be replaced underneath it. The native side checks again on each write.
  Future<void> _closeGame() async {
    if (!await EngineService.gameRunning()) return;
    if (!await _mayCloseGame()) throw const _Cancelled();
    if (!await EngineService.stopGame()) {
      throw 'Mobile Legends could not be closed. Nothing was changed';
    }
  }

  OperationState _failure(Object e) => OperationState(
      message: e is _Cancelled
          ? 'Cancelled. Nothing was changed'
          : 'Failed: ${_msg(e)}');

  /// Pulls the newest catalog. Returns an error message, or null when it
  /// worked; the catalog already on the phone stays in use either way.
  Future<String?> reloadCatalog() async {
    if (_syncing) return null;
    _syncing = true;
    notifyListeners();
    String? error;
    try {
      _catalog = await CatalogApi.sync(_catalog?.generated, _listSource);
      _loadError = null;
    } on SocketException {
      error = 'No internet connection';
    } catch (e) {
      error = _msg(e);
    }
    _syncing = false;
    notifyListeners();
    return error;
  }

  /// Favorites and the manifest store the link they were saved with. Prefer
  /// whatever the current catalog offers for the same skin.
  String _currentLink(Favorite fav) {
    for (final h in heroes) {
      if (h.heroInfo.id != fav.heroId) continue;
      for (final s in h.skins) {
        if (s.name != fav.skinName) continue;
        for (final d in h.defaultSkins) {
          if (d.skinInfo == s.id && d.sc.isNotEmpty) return d.sc;
        }
      }
    }
    return fav.skinSc;
  }

  /// Tries every known link to the file. Each result is checked against the
  /// checksum recorded in the catalog.
  Future<DownloadResult> _download(String sc, String path) async {
    final info = packageFor(sc);
    if (info != null && !info.available) {
      return const DownloadResult(
          ok: false, error: 'This package no longer exists at any source');
    }
    final blob = info?.blobSha ?? '';
    final sha = blob.isEmpty ? null : blob;
    var result = await EngineService.downloadFile(sc, path, blobSha: sha);
    // Without a checksum another link could be a different file.
    for (final url in sha == null ? const <String>[] : info!.alt) {
      if (result.ok) break;
      result = await EngineService.downloadFile(url, path, blobSha: sha);
    }
    return result;
  }

  bool isFavorite(int heroId, String skinName) =>
      _favorites.any((f) => f.heroId == heroId && f.skinName == skinName);

  Future<void> addFavorite(HeroEntry hero, String skinName, String image, String sc) async {
    if (isFavorite(hero.heroInfo.id, skinName)) return;
    _favorites.removeWhere((f) => f.heroId == hero.heroInfo.id);
    _favorites.add(Favorite(
      heroName: hero.heroInfo.name,
      heroId: hero.heroInfo.id,
      skinName: skinName,
      skinImage: image,
      skinSc: sc,
    ));
    notifyListeners();
    await _saveFavorites();
  }

  Future<void> removeFavorite(int heroId, String skinName) async {
    _favorites.removeWhere((f) => f.heroId == heroId && f.skinName == skinName);
    notifyListeners();
    await _saveFavorites();
  }

  Future<void> _saveFavorites() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'favorites',
      jsonEncode(_favorites.map((f) => f.toJson()).toList()),
    );
  }

  String _safeName(Favorite fav) =>
      '${fav.heroName}-${fav.skinName}'.replaceAll(RegExp(r'[^A-Za-z0-9._\-]'), '_');

  Future<File> _cachedZip(Favorite fav) async {
    final cache = await EngineService.cacheDir();
    await cache.create(recursive: true);
    final blob = packageFor(_currentLink(fav))?.blobSha ?? '';
    final tag = blob.length < 8 ? '' : '-${blob.substring(0, 8)}';
    return File('${cache.path}/${_safeName(fav)}$tag.zip');
  }

  Future<void> _deleteCachedZip(File zip) async {
    try {
      if (zip.existsSync()) await zip.delete();
    } catch (_) {}
  }

  /// Keeps recent packages for quick restores, within a size limit.
  Future<void> cleanupCache({int maxAgeDays = 30}) async {
    try {
      final cache = await EngineService.cacheDir();
      if (!await cache.exists()) return;
      final files = [
        await for (final f in cache.list())
          if (f is File) (file: f, stat: await f.stat()),
      ]..sort((a, b) => b.stat.modified.compareTo(a.stat.modified));
      final now = DateTime.now();
      var total = 0;
      for (final f in files) {
        final stale = now.difference(f.stat.modified).inDays > maxAgeDays ||
            f.file.path.endsWith('.tmp');
        if (stale || total + f.stat.size > _maxCacheBytes) {
          await f.file.delete();
        } else {
          total += f.stat.size;
        }
      }
      _cacheBytes = total;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> clearPackageCache() async {
    if (_operation.running) return;
    try {
      final cache = await EngineService.cacheDir();
      if (await cache.exists()) await cache.delete(recursive: true);
    } catch (_) {}
    _cacheBytes = 0;
    notifyListeners();
  }

  Future<void> _acquireOpLock() async {
    while (_opLock != null) {
      await _opLock!.future;
    }
    _opLock = Completer<void>();
    _closeAnswer = null;
  }

  void _releaseOpLock() {
    final c = _opLock;
    _opLock = null;
    c?.complete();
    unawaited(cleanupCache());
  }

  static const int _injectStepCount = 5;

  String _skinKey(Favorite fav) => '${fav.heroId}:${fav.skinName}';

  bool isActiveSkin(int heroId, String skinName) =>
      _manifest.any((m) => m.heroId == heroId && m.skinName == skinName);

  Future<void> _injectFavorite(
    Favorite fav, {
    required int index,
    required int count,
  }) async {
    final key = _skinKey(fav);
    void report(int step, String label) {
      _operation = OperationState(
        running: true,
        message: 'Installing ${fav.skinName}',
        done: index,
        total: count,
        step: step,
        stepTotal: _injectStepCount,
        stepLabel: label,
        activeKey: key,
      );
      notifyListeners();
    }

    report(0, 'Preparing');
    final sc = _currentLink(fav);
    if (sc.isEmpty) throw 'No download URL for ${fav.skinName}';
    final game = await EngineService.findGame();
    if (game == null) throw 'Mobile Legends is not installed';
    if (!await _mayCloseGame()) throw const _Cancelled();

    final zip = await _cachedZip(fav);
    final stage = await EngineService.skinStage();

    try {
      Future<void> download() async {
        await _deleteCachedZip(zip);
        final dl = await _download(sc, zip.path);
        if (!dl.ok || !await zip.exists() || await zip.length() == 0) {
          await _deleteCachedZip(zip);
          throw 'Download failed for ${fav.skinName}'
              '${dl.error != null ? ': ${dl.error}' : ''}';
        }
      }

      final cached = await zip.exists() && await zip.length() > 0;
      report(1, cached ? 'Using cached skin' : 'Downloading skin');
      if (!cached) await download();

      report(2, 'Validating archive');
      final extracted = Directory('${stage.path}/new');
      Future<({List<String> files, String? patch})> extract() =>
          EngineService.stageSkin(zip.path, extracted.path);
      ({List<String> files, String? patch}) staged;
      try {
        staged = await extract();
      } on PlatformException {
        if (!cached) rethrow;
        if (await extracted.exists()) await extracted.delete(recursive: true);
        report(1, 'Downloading skin');
        await download();
        staged = await extract();
      }
      final patch = staged.patch == null
          ? <String, dynamic>{}
          : jsonDecode(staged.patch!) as Map<String, dynamic>;
      final patchFiles = patch['files'] as Map<String, dynamic>? ?? const {};
      if (staged.files.isEmpty && patchFiles.isEmpty) {
        throw 'Package has no usable skin files';
      }
      final installed = InjectedSkin(
        heroName: fav.heroName,
        heroId: fav.heroId,
        skinName: fav.skinName,
        skinImage: fav.skinImage,
        skinSc: sc,
        files: staged.files,
        patch: patch,
        cachedZip: zip.uri.pathSegments.last,
      );

      report(3, 'Preparing game files');
      await _closeGame();
      report(4, 'Applying skin');
      await _applySkinChange(game, fav.heroId, stage, installed);
      _addHistory(fav);
    } finally {
      try {
        await stage.delete(recursive: true);
      } catch (_) {}
    }
  }

  Iterable<String> _skinPaths(InjectedSkin skin) =>
      [...skin.files, ...skin.patchFiles.keys];

  Future<File> _installedZip(InjectedSkin skin) async {
    if (skin.cachedZip.isNotEmpty &&
        !skin.cachedZip.contains(RegExp(r'[/\\]'))) {
      final dir = await EngineService.cacheDir();
      return File('${dir.path}/${skin.cachedZip}');
    }
    return _cachedZip(Favorite(
      heroName: skin.heroName,
      heroId: skin.heroId,
      skinName: skin.skinName,
      skinImage: skin.skinImage,
      skinSc: skin.skinSc,
    ));
  }

  Future<void> _applySkinChange(
      GameTarget game, int heroId, Directory stage, InjectedSkin? incoming) async {
    final previous = _manifest.where((skin) => skin.heroId == heroId);
    final next = [
      ..._manifest.where((skin) => skin.heroId != heroId),
      if (incoming != null) incoming,
    ];
    final paths = {
      ...previous.expand(_skinPaths),
      if (incoming != null) ..._skinPaths(incoming),
    }.toList();
    final originals = await EngineService.originalsDir();
    final index = File('${originals.path}/index.json');
    final saved = await index.exists()
        ? jsonDecode(await index.readAsString()) as Map<String, dynamic>
        : <String, dynamic>{};
    final orig = (saved['orig'] as List? ?? const []).cast<String>().toSet();
    final added = (saved['new'] as List? ?? const []).cast<String>().toSet();
    final written = Map<String, String>.from(saved['written'] as Map? ?? {});
    final live = paths.map((p) => '${game.assetsDir}/$p').toList();
    final fingerprints = await EngineService.fileFingerprints(live);
    final current = Map<String, String?>.fromIterables(paths, fingerprints);
    final previouslyInstalled = _manifest.expand(_skinPaths).toSet();
    final refreshedPaths = <String>{};

    Future<void> saveIndex() async {
      await originals.create(recursive: true);
      final temp = File('${index.path}.tmp');
      await temp.writeAsString(jsonEncode({
        'orig': orig.toList(),
        'new': added.toList(),
        'written': written,
      }), flush: true);
      await temp.rename(index.path);
    }

    for (final path in paths) {
      final refreshed = written.containsKey(path) &&
          current[path] != null && written[path] != current[path];
      if (refreshed) refreshedPaths.add(path);
      final known = orig.contains(path) || added.contains(path) ||
          previouslyInstalled.contains(path);
      if (!refreshed && known) continue;
      if (current[path] == null) {
        orig.remove(path);
        added.add(path);
      } else {
        final copied = await EngineService.copyFiles(
            ['${game.assetsDir}/$path'], ['${originals.path}/$path']);
        if (!copied.single) throw StateError('Could not back up $path');
        orig.add(path);
        added.remove(path);
      }
      written.remove(path);
    }
    await saveIndex();

    final writes = <String, String>{};
    final deletes = <String>{};
    final released = <String>{};
    final patched = '${stage.path}/patched';
    final fallback = '${stage.path}/fallback';
    final replays = <InjectedSkin, List<String>>{};

    for (final path in paths) {
      bool owns(InjectedSkin skin) =>
          skin.files.contains(path) || skin.patchFiles.containsKey(path);
      final owners = next.where(owns).toList();
      final winner = owners.lastOrNull;
      final original = '${originals.path}/$path';
      final runs = [
        for (final skin in owners)
          if (skin.patchFiles[path] case final List<dynamic> group) group,
      ];
      if (runs.isNotEmpty) {
        if (!orig.contains(path)) continue;
        final output = '$patched/$path';
        if (await EngineService.patchAtlas(original, output, runs)) {
          writes[path] = output;
        } else if (previouslyInstalled.contains(path) &&
            !refreshedPaths.contains(path)) {
          writes[path] = original;
        }
      } else if (winner != null) {
        if (identical(winner, incoming)) {
          writes[path] = '${stage.path}/new/$path';
          continue;
        }
        final oldOwners = _manifest.where(owns);
        if (identical(winner, oldOwners.lastOrNull) &&
            !oldOwners.any((skin) => skin.patchFiles.containsKey(path)) &&
            current[path] != null &&
            !refreshedPaths.contains(path)) {
          continue;
        }
        replays.putIfAbsent(winner, () => []).add(path);
      } else {
        if (orig.contains(path) && !refreshedPaths.contains(path)) {
          writes[path] = original;
        } else if (added.contains(path) && current[path] != null) {
          deletes.add(path);
        }
        released.add(path);
      }
    }

    var replayIndex = 0;
    for (final entry in replays.entries) {
      final target = '$fallback/${replayIndex++}';
      final zip = await _installedZip(entry.key);
      var available = <String>[];
      if (await zip.exists()) {
        try {
          available = (await EngineService.stageSkin(
              zip.path, target, files: entry.value)).files;
        } on PlatformException {
          // An evicted or damaged cached package cannot supply the old version.
        }
      }
      for (final path in entry.value) {
        if (available.contains(path)) {
          writes[path] = '$target/$path';
        } else if (orig.contains(path)) {
          writes[path] = '${originals.path}/$path';
        } else if (added.contains(path) && current[path] != null) {
          deletes.add(path);
        }
      }
    }

    final changed = [...writes.keys, ...deletes];
    final existing = changed.where((path) => current[path] != null).toList();
    final rollback = '${stage.path}/rollback';
    final backedUp = await EngineService.copyFiles(
        existing.map((path) => '${game.assetsDir}/$path').toList(),
        existing.map((path) => '$rollback/$path').toList());
    if (backedUp.any((ok) => !ok)) throw StateError('Game files changed during preparation');

    try {
      final done = await EngineService.copyFiles(writes.values.toList(),
          writes.keys.map((path) => '${game.assetsDir}/$path').toList());
      if (done.any((ok) => !ok)) throw StateError('A staged skin file is missing');
      await EngineService.deleteFiles(
          deletes.map((path) => '${game.assetsDir}/$path').toList());
      final updated = await EngineService.fileFingerprints(
          writes.keys.map((path) => '${game.assetsDir}/$path').toList());
      for (final (i, path) in writes.keys.indexed) {
        final fingerprint = updated[i];
        if (fingerprint == null) throw StateError('Could not read installed file $path');
        written[path] = fingerprint;
      }
      for (final path in paths) {
        if (released.contains(path)) {
          written.remove(path);
        } else if (deletes.contains(path) ||
            (added.contains(path) &&
                current[path] == null &&
                !writes.containsKey(path))) {
          written[path] = '';
        } else if (orig.contains(path) && !writes.containsKey(path)) {
          final fingerprint = current[path];
          if (fingerprint != null) written[path] = fingerprint;
        }
      }
      orig.removeAll(released);
      added.removeAll(released);
      await saveIndex();
    } catch (_) {
      await EngineService.copyFiles(
          existing.map((path) => '$rollback/$path').toList(),
          existing.map((path) => '${game.assetsDir}/$path').toList());
      await EngineService.deleteFiles(changed
          .where((path) => current[path] == null)
          .map((path) => '${game.assetsDir}/$path').toList());
      rethrow;
    }
    _manifest = next;
    await _saveManifest();
    for (final path in released) {
      await _deleteFile(File('${originals.path}/$path'));
    }
    notifyListeners();
  }

  Future<void> removeSkin(int heroId) async {
    if (_operation.running) return;
    final skin = _manifest.where((item) => item.heroId == heroId).firstOrNull;
    if (skin == null) return;
    _operation = OperationState(running: true, message: 'Removing ${skin.skinName}');
    notifyListeners();
    await _acquireOpLock();
    try {
      final game = await EngineService.findGame();
      if (game == null) throw 'Mobile Legends is not installed';
      await _closeGame();
      final stage = await EngineService.skinStage();
      try {
        await _applySkinChange(game, heroId, stage, null);
        _finishSingle('Removed ${skin.skinName}');
      } finally {
        try {
          await stage.delete(recursive: true);
        } catch (_) {}
      }
    } catch (e) {
      _operation = _failure(e);
    } finally {
      _releaseOpLock();
    }
    notifyListeners();
  }

  void _finishSingle(String message) {
    _operation = OperationState(
      running: false,
      message: message,
      done: 1,
      total: 1,
      step: _injectStepCount,
      stepTotal: _injectStepCount,
      stepLabel: 'Done',
    );
  }

  Future<void> injectSkin(HeroEntry hero, String skinName, String image, String sc) async {
    if (_operation.running) return;
    _operation = OperationState(
      running: true,
      message: 'Installing $skinName',
      total: 1,
      stepTotal: _injectStepCount,
    );
    notifyListeners();
    try {
      await _acquireOpLock();
      try {
        await _injectFavorite(Favorite(
          heroName: hero.heroInfo.name,
          heroId: hero.heroInfo.id,
          skinName: skinName,
          skinImage: image,
          skinSc: sc,
        ), index: 0, count: 1);
        _finishSingle('Installed: $skinName');
      } finally {
        _releaseOpLock();
      }
    } catch (e) {
      _operation = _failure(e);
    }
    notifyListeners();
  }

  Future<void> injectSkinToSkin(
      HeroEntry hero, String fromSkin, String toSkin, String sc) async {
    if (_operation.running) return;
    final label = '$fromSkin → $toSkin';
    _operation = OperationState(
      running: true,
      message: 'Installing $label',
      total: 1,
      stepTotal: _injectStepCount,
    );
    notifyListeners();
    try {
      await _acquireOpLock();
      try {
        await _injectFavorite(Favorite(
          heroName: hero.heroInfo.name,
          heroId: hero.heroInfo.id,
          skinName: label,
          skinImage: '',
          skinSc: sc,
        ), index: 0, count: 1);
        _finishSingle('Installed: $label');
      } finally {
        _releaseOpLock();
      }
    } catch (e) {
      _operation = _failure(e);
    }
    notifyListeners();
  }

  Future<void> injectSkinFromFavorite(Favorite fav) async {
    if (_operation.running) return;
    _operation = OperationState(
      running: true,
      message: 'Installing ${fav.skinName}',
      total: 1,
      stepTotal: _injectStepCount,
    );
    notifyListeners();
    try {
      await _acquireOpLock();
      try {
        await _injectFavorite(fav, index: 0, count: 1);
        _finishSingle('Installed: ${fav.skinName}');
      } finally {
        _releaseOpLock();
      }
    } catch (e) {
      _operation = _failure(e);
    }
    notifyListeners();
  }

  Future<void> injectAllFavorites() async {
    if (_operation.running || _favorites.isEmpty) return;
    final all = List<Favorite>.from(_favorites);
    final pending =
        all.where((f) => !isActiveSkin(f.heroId, f.skinName)).toList();
    final skipped = all.length - pending.length;

    if (pending.isEmpty) {
      _operation = OperationState(
        running: false,
        message: 'All ${all.length} saved skins are already installed',
        done: all.length,
        total: all.length,
        step: _injectStepCount,
        stepTotal: _injectStepCount,
        stepLabel: 'Done',
      );
      notifyListeners();
      return;
    }

    _operation = OperationState(
      running: true,
      message: 'Installing saved skins',
      total: pending.length,
      stepTotal: _injectStepCount,
    );
    notifyListeners();

    await _acquireOpLock();
    try {
      if (!await _mayCloseGame()) throw const _Cancelled();
      final failures = <String>[];
      for (var i = 0; i < pending.length; i++) {
        final fav = pending[i];
        try {
          await _injectFavorite(fav, index: i, count: pending.length);
        } on _Cancelled {
          rethrow;
        } catch (e) {
          failures.add('${fav.skinName}: ${_msg(e)}');
        }
      }

      final ok = pending.length - failures.length;
      final maxShow = 8;
      final shown = failures.take(maxShow).join('\n');
      final extra = failures.length > maxShow
          ? '\n...and ${failures.length - maxShow} more'
          : '';
      _operation = OperationState(
        running: false,
        message: 'Installed $ok, skipped $skipped, failed ${failures.length}'
            '${failures.isNotEmpty ? '\n$shown$extra' : ''}',
        done: ok,
        total: pending.length,
        step: _injectStepCount,
        stepTotal: _injectStepCount,
        stepLabel: 'Done',
      );
    } catch (e) {
      _operation = _failure(e);
    } finally {
      _releaseOpLock();
    }
    notifyListeners();
  }

  Future<void> advancedRestore() async {
    if (_operation.running) return;
    final targets = _restoreTargets();
    if (targets.isEmpty) {
      _operation = const OperationState(
        running: false,
        message: 'No installed skins to restore',
      );
      notifyListeners();
      return;
    }
    final game = await EngineService.findGame();
    if (game == null) {
      _operation = const OperationState(
        running: false,
        message: 'Failed: Mobile Legends is not installed',
      );
      notifyListeners();
      return;
    }

    _operation = OperationState(
      running: true,
      message: 'Restoring skins',
      total: targets.length,
      stepTotal: _injectStepCount,
    );
    notifyListeners();

    await _acquireOpLock();
    try {
      await _closeGame();
      await EngineService.clearRepairMarkers(game.assetsDir, game.dataDir);
      var failures = 0;
      for (var i = 0; i < targets.length; i++) {
        try {
          await _injectFavorite(targets[i], index: i, count: targets.length);
        } on _Cancelled {
          rethrow;
        } catch (_) {
          failures++;
        }
      }
      _operation = OperationState(
        running: false,
        message: 'Restored: '
            '${targets.length - failures} ok, $failures failed',
        done: targets.length - failures,
        total: targets.length,
        step: _injectStepCount,
        stepTotal: _injectStepCount,
        stepLabel: 'Done',
      );
    } catch (e) {
      _operation = _failure(e);
    } finally {
      _releaseOpLock();
    }
    notifyListeners();
  }

  List<Favorite> _restoreTargets() {
    final byHero = <int, Favorite>{};
    for (final entry in _manifest) {
      final match = _favorites.where(
        (f) => f.heroId == entry.heroId && f.skinName == entry.skinName,
      );
      final fav = match.isNotEmpty
          ? match.first
          : Favorite(
              heroName: entry.heroName,
              heroId: entry.heroId,
              skinName: entry.skinName,
              skinImage: entry.skinImage,
              skinSc: entry.skinSc,
            );
      if (fav.skinSc.isEmpty) continue;
      byHero[entry.heroId] = fav;
    }
    if (byHero.isEmpty) {
      for (final fav in _favorites) {
        if (fav.skinSc.isEmpty) continue;
        byHero.putIfAbsent(fav.heroId, () => fav);
      }
    }
    return byHero.values.toList();
  }

  Future<void> _saveManifest() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'injected_manifest',
      jsonEncode(_manifest.map((m) => m.toJson()).toList()),
    );
  }

  List<History> get history => _history;

  void _addHistory(Favorite fav) {
    _history = [
      History(
          heroName: fav.heroName,
          skinName: fav.skinName,
          timestamp: DateTime.now().millisecondsSinceEpoch),
      ..._history.where(
          (h) => !(h.heroName == fav.heroName && h.skinName == fav.skinName)),
    ].take(200).toList();
    _saveHistory();
  }

  Future<void> clearHistory() async {
    _history = [];
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('history');
  }

  Future<void> _saveHistory() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'history',
      jsonEncode(_history.map((h) => h.toJson()).toList()),
    );
  }

  String _cosmeticKey(CosmeticCategory category, String title) =>
      '${category.id}|$title';

  String _sanitizeFileName(String name) =>
      name.replaceAll(RegExp(r'[^A-Za-z0-9._\-]'), '_');

  Future<void> _deleteFile(File file) async {
    try {
      if (file.existsSync()) await file.delete();
    } catch (_) {}
  }

  Future<void> injectCosmetic(
      CosmeticCategory category, CosmeticItem item) async {
    if (_operation.running) return;
    if (item.sc.isEmpty) {
      _operation = OperationState(
          running: false,
          message: 'Failed: no download URL for ${item.title}');
      notifyListeners();
      return;
    }
    final game = await EngineService.findGame();
    if (game == null) {
      _operation = OperationState(
          running: false, message: 'Failed: Mobile Legends is not installed');
      notifyListeners();
      return;
    }

    _operation = OperationState(
        running: true, message: 'Installing ${item.title}', total: 1);
    notifyListeners();
    try {
      await _acquireOpLock();
      try {
        if (!await _mayCloseGame()) throw const _Cancelled();
        final cache = await EngineService.cacheDir();
        await cache.create(recursive: true);
        final zip = File(
            '${cache.path}/${category.id}_${_sanitizeFileName(item.title)}.zip');
        if (!zip.existsSync() || zip.lengthSync() == 0) {
          final dl = await _download(item.sc, zip.path);
          if (!dl.ok) {
            await _deleteFile(zip);
            throw 'Download failed for ${item.title}'
                '${dl.error != null ? ': ${dl.error}' : ''}';
          }
          if (!zip.existsSync() || zip.lengthSync() == 0) {
            await _deleteFile(zip);
            throw 'Download produced empty file for ${item.title}';
          }
          try {
            final raf = await zip.open();
            final sig = await raf.read(4);
            await raf.close();
            if (!(sig.length == 4 && sig[0] == 0x50 && sig[1] == 0x4B)) {
              await _deleteFile(zip);
              throw 'Downloaded file is not a valid zip for ${item.title}';
            }
          } catch (e) {
            if (e.toString().contains('valid zip')) rethrow;
            await _deleteFile(zip);
            throw 'Invalid zip file for ${item.title}';
          }
        }
        await _closeGame();
        final uz = await EngineService.unzip(zip.path, game.assetsDir);
        if (!uz.ok) {
          await _deleteFile(zip);
          throw 'Extraction failed for ${item.title}'
              '${uz.error != null ? ': ${uz.error}' : ''}';
        }
        _injectedCosmetics = {..._injectedCosmetics, _cosmeticKey(category, item.title)};
        await _saveInjectedCosmetics();
        _operation = OperationState(
            running: false,
            message: 'Installed: ${item.title}',
            done: 1,
            total: 1);
      } finally {
        _releaseOpLock();
      }
    } catch (e) {
      _operation = _failure(e);
    }
    notifyListeners();
  }

  Future<void> restoreCosmetic(
      CosmeticCategory category, CosmeticItem item) async {
    final key = _cosmeticKey(category, item.title);
    if (!_injectedCosmetics.contains(key)) return;
    _injectedCosmetics = {..._injectedCosmetics}..remove(key);
    await _saveInjectedCosmetics();
    _operation = OperationState(
        running: false, message: 'Removed injected mark: ${item.title}');
    notifyListeners();
  }

  Future<void> _saveInjectedCosmetics() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'injected_cosmetics',
      jsonEncode(
          _injectedCosmetics.map((k) => {'key': k}).toList()),
    );
  }

  String _msg(Object e) => e.toString().replaceFirst('Exception: ', '');
}
