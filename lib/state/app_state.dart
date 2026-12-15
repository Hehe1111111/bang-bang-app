import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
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
  String _shizukuState = 'unavailable';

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
    _shizukuState = await EngineService.shizukuState();
    _shizukuDetail = await EngineService.shizukuDetail();
    notifyListeners();
  }

  Future<void> requestShizukuPermission() async {
    await EngineService.requestShizukuPermission();
    await Future<void>.delayed(const Duration(seconds: 1));
    await refreshEnv();
  }

  Future<void> bindShizuku() async {
    await EngineService.bindShizuku();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await refreshEnv();
  }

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
      final last = prefs.getInt('last_sync') ?? 0;
      final now = DateTime.now().millisecondsSinceEpoch;
      if ((now - last).abs() < _syncEvery.inMilliseconds) return;
      if (await reloadCatalog() == null) await prefs.setInt('last_sync', now);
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
    final entries = <String>[];
    var extractionStarted = false;

    try {
      var zipEntries = zip.existsSync()
          ? await EngineService.listZipEntries(zip.path)
          : const <(String, int)>[];
      report(1, zipEntries.isEmpty ? 'Downloading skin' : 'Using cached skin');
      if (zipEntries.isEmpty) {
        await _deleteCachedZip(zip);
        final dl = await _download(sc, zip.path);
        if (!dl.ok) {
          throw 'Download failed for ${fav.skinName}'
              '${dl.error != null ? ': ${dl.error}' : ''}';
        }
        if (!zip.existsSync() || zip.lengthSync() == 0) {
          throw 'Download produced empty file for ${fav.skinName}';
        }
        zipEntries = await EngineService.listZipEntries(zip.path);
      }

      report(2, 'Validating archive');
      if (zipEntries.isEmpty) {
        throw 'Downloaded file is not a valid zip for ${fav.skinName}';
      }
      entries.addAll(zipEntries.map((e) => e.$1));

      report(3, 'Extracting files');
      await _closeGame();
      await _backupOriginals(game, entries);
      extractionStarted = true;
      final uz = await EngineService.unzip(zip.path, game.assetsDir);
      if (!uz.ok) {
        throw 'Extraction failed for ${fav.skinName}'
            '${uz.error != null ? ': ${uz.error}' : ''}';
      }

      report(4, 'Cleaning up old files');
      await _removeStaleFiles(game, fav.heroId, entries);

      _recordInjected(InjectedSkin(
        heroName: fav.heroName,
        heroId: fav.heroId,
        skinName: fav.skinName,
        skinImage: fav.skinImage,
        skinSc: sc,
        files: entries,
      ));
      _addHistory(fav);
    } catch (e) {
      if (extractionStarted) {
        await _restoreOrDelete(game, entries);
      }
      if (e is! _Cancelled) await _deleteCachedZip(zip);
      rethrow;
    }
  }

  Future<void> _removeStaleFiles(
      GameTarget game, int heroId, List<String> newFiles) async {
    final next = newFiles.toSet();
    final previous = _manifest
        .where((m) => m.heroId == heroId)
        .expand((m) => m.files)
        .toSet();
    final referencedByOtherHeroes = _manifest
        .where((m) => m.heroId != heroId)
        .expand((m) => m.files)
        .toSet();
    final stale = previous
        .where((p) => !next.contains(p) && !referencedByOtherHeroes.contains(p))
        .toList();
    if (stale.isEmpty) return;
    await _restoreOrDelete(game, stale);
  }

  // Backups of the game's own files. Index: {"orig": [paths backed up],
  // "new": [paths that did not exist before a skin added them]}.
  Future<File> _originalsIndex() async =>
      File('${(await EngineService.originalsDir()).path}/index.json');

  Future<({Set<String> orig, Set<String> added})> _loadOriginals() async {
    try {
      final f = await _originalsIndex();
      if (f.existsSync()) {
        final m = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        return (
          orig: {...(m['orig'] as List? ?? const []).cast<String>()},
          added: {...(m['new'] as List? ?? const []).cast<String>()},
        );
      }
    } catch (_) {}
    return (orig: <String>{}, added: <String>{});
  }

  Future<void> _saveOriginals(Set<String> orig, Set<String> added) async {
    final f = await _originalsIndex();
    await f.parent.create(recursive: true);
    await f.writeAsString(
        jsonEncode({'orig': orig.toList(), 'new': added.toList()}));
  }

  /// Copies the game's own version of every file the package is about to
  /// overwrite, unless it is already backed up or was put there by a skin.
  Future<void> _backupOriginals(GameTarget game, List<String> entries) async {
    final idx = await _loadOriginals();
    final installed = _manifest.expand((m) => m.files).toSet();
    final todo = entries
        .where((p) =>
            !p.endsWith('/') &&
            !idx.orig.contains(p) &&
            !idx.added.contains(p) &&
            !installed.contains(p))
        .toList();
    if (todo.isEmpty) return;
    final dir = (await EngineService.originalsDir()).path;
    final had = await EngineService.copyFiles(
      todo.map((p) => '${game.assetsDir}/$p').toList(),
      todo.map((p) => '$dir/$p').toList(),
    );
    for (var i = 0; i < todo.length; i++) {
      (i < had.length && had[i] ? idx.orig : idx.added).add(todo[i]);
    }
    await _saveOriginals(idx.orig, idx.added);
  }

  /// Puts the game's own file back, deletes files a skin added, and leaves
  /// anything without backup info alone (installed before backups existed).
  Future<void> _restoreOrDelete(GameTarget game, Iterable<String> paths) async {
    try {
      final idx = await _loadOriginals();
      final dir = (await EngineService.originalsDir()).path;
      final restore = paths.where(idx.orig.contains).toList();
      final remove = paths.where(idx.added.contains).toList();
      if (restore.isNotEmpty) {
        final ok = await EngineService.copyFiles(
          restore.map((p) => '$dir/$p').toList(),
          restore.map((p) => '${game.assetsDir}/$p').toList(),
        );
        final done = <String>[
          for (var i = 0; i < restore.length; i++)
            if (i < ok.length && ok[i]) restore[i]
        ];
        for (final p in done) {
          idx.orig.remove(p);
          try {
            final b = File('$dir/$p');
            if (b.existsSync()) await b.delete();
          } catch (_) {}
        }
      }
      if (remove.isNotEmpty) {
        await _deleteAssetFiles(game, remove);
        idx.added.removeAll(remove);
      }
      await _saveOriginals(idx.orig, idx.added);
    } catch (_) {}
  }

  Future<void> _deleteAssetFiles(GameTarget game, Iterable<String> paths) async {
    final list = paths.map((p) => '${game.assetsDir}/$p').toList();
    if (list.isEmpty) return;
    try {
      await EngineService.deleteFiles(list);
    } catch (_) {}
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

  void _recordInjected(InjectedSkin injected) {
    _manifest = _manifest
            .where((m) => m.heroId != injected.heroId)
            .toList() +
        [injected];
    notifyListeners();
    _saveManifest();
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
