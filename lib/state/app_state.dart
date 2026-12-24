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
import '../util/format.dart';

/// The parts of one install, with the share of its time already behind it.
/// The download takes most of it.
enum InstallStep {
  preparing('Preparing', 0),
  downloading('Downloading', 0.04),
  checking('Checking files', 0.76),
  staging('Preparing game files', 0.84),
  applying('Applying', 0.9);

  const InstallStep(this.label, this.start);

  final String label;
  final double start;
}

enum OpOutcome { done, failed, cancelled }

class OperationState {
  final bool running;
  final String message;

  /// How it ended; null while it runs and before the first one.
  final OpOutcome? outcome;

  /// Items finished, of [total]. A restore has no parts and a [total] of 0.
  final int done;
  final int total;
  final InstallStep? step;

  /// Progress within the current item, 0 to 1.
  final double part;

  /// What the current item is doing.
  final String detail;

  /// The skin or extra being worked on, see [AppState.skinKey].
  final String activeKey;

  const OperationState({
    this.running = false,
    this.message = '',
    this.outcome,
    this.done = 0,
    this.total = 0,
    this.step,
    this.part = 0,
    this.detail = '',
    this.activeKey = '',
  });

  /// Over all items; null when it cannot be known.
  double? get fraction =>
      total <= 0 ? null : ((done + part) / total).clamp(0.0, 1.0);
}

/// The user chose not to close the game, so nothing was changed.
class _Cancelled implements Exception {
  const _Cancelled();
}

class AppState extends ChangeNotifier {
  static const _syncEvery = Duration(minutes: 30);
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
  Map<int, String> _activeSkins = const {};
  List<InjectedSkin> _outdatedSkins = const [];
  List<History> _history = [];
  Set<String> _injectedCosmetics = {};

  OperationState _operation = const OperationState();
  OperationState get operation => _operation;

  GameTarget? _game;
  bool _storageGranted = false;
  String _shizukuState = 'waiting';

  StreamSubscription<String>? _resumeSub;

  Completer<void>? _opLock;

  /// What the running operation could not put back, for its final message.
  final _notices = <String>{};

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

  /// A `ShizukuManager.State` wire name; `bound` means ready.
  String get shizukuState => _shizukuState;

  /// One-line human readable reason for [shizukuState].
  String get shizukuDetail => _shizukuDetail;
  bool get shizukuReady => _shizukuState == 'bound';

  List<CosmeticItem> cosmetics(CosmeticCategory category) =>
      _catalog?.cosmetics[category] ?? const [];

  bool isCosmeticInjected(CosmeticCategory category, String title) =>
      _injectedCosmetics.contains(cosmeticKey(category, title));

  Set<String> get injectedCosmetics => _injectedCosmetics;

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
    _updateActiveSkins();
    _history = _decodeList(prefs.getString('history'))
        .map((e) => History.fromJson(e))
        .toList();
    _injectedCosmetics = _decodeList(prefs.getString('injected_cosmetics'))
        .map((e) => e['key'] as String? ?? '')
        .where((k) => k.isNotEmpty)
        .toSet()
      ..addAll(_manifest.map((s) => s.extra).where((k) => k.isNotEmpty));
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
    if (isReady) unawaited(_recover());
  }

  var _recovering = false;

  /// Finishes the cleanup of a change that the app was killed in the middle of.
  /// Waits for another time rather than closing a running game.
  Future<void> _recover() async {
    if (_recovering || _operation.running || _opLock != null) return;
    _recovering = true;
    try {
      final originals = await EngineService.originalsDir();
      final index = File('${originals.path}/index.json');
      if (!await index.exists()) return;
      final saved = jsonDecode(await index.readAsString());
      if (((saved as Map)['dirty'] as List? ?? const []).isEmpty) return;
      final game = await EngineService.findGame();
      if (game == null || await EngineService.gameRunning()) return;
      await _run('Cleaning up an interrupted install', () async {
        await _withStage((stage) => _applySkinChange(game, '', stage, null));
        return 'Cleaned up an interrupted install';
      });
    } catch (_) {
      // Unreadable index: the next install reports it.
    } finally {
      _recovering = false;
    }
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
      _catalog = await CatalogApi.load(source: _listSource);
      _updateActiveSkins();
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
      if (await reloadCatalog() == null) {
        await prefs.setInt('last_sync_catalog_v2', now);
      }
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

  /// Runs [body] as the one operation of the app. It returns the message for
  /// the end; what it throws is shown as the failure.
  Future<void> _run(String message, Future<String> Function() body,
      {String key = '', int total = 0}) async {
    if (_operation.running) return;
    _operation = OperationState(
        running: true, message: message, activeKey: key, total: total);
    notifyListeners();
    await _acquireOpLock();
    try {
      final result = await body();
      _operation = OperationState(
          outcome: OpOutcome.done,
          message: [result, ..._notices].join('\n'),
          activeKey: key);
    } on _Cancelled {
      _operation = const OperationState(
          outcome: OpOutcome.cancelled,
          message: 'Cancelled. Nothing was changed');
    } catch (e) {
      _operation = OperationState(
          outcome: OpOutcome.failed, message: 'Failed: ${_msg(e)}');
    } finally {
      _releaseOpLock();
    }
    notifyListeners();
  }

  /// A folder for the files of one change, gone afterwards.
  Future<T> _withStage<T>(Future<T> Function(Directory stage) body) async {
    final stage = await EngineService.skinStage();
    try {
      return await body(stage);
    } finally {
      try {
        await stage.delete(recursive: true);
      } catch (_) {}
    }
  }

  Future<GameTarget> _requireGame() async =>
      await EngineService.findGame() ??
      (throw 'Mobile Legends is not installed');

  /// Pulls the newest catalog. Returns an error message, or null when it
  /// worked; the catalog already on the phone stays in use either way.
  Future<String?> reloadCatalog() async {
    if (_syncing) return null;
    _syncing = true;
    notifyListeners();
    String? error;
    try {
      _catalog = await CatalogApi.sync(_catalog?.generated, _listSource);
      _updateActiveSkins();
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
  /// whatever the current catalog offers for the same item.
  String _currentLink(InjectedSkin item) {
    if (item.extra.isNotEmpty) {
      for (final category in CosmeticCategory.values) {
        for (final c in cosmetics(category)) {
          if (cosmeticKey(category, c.title) == item.extra && c.sc.isNotEmpty) {
            return c.sc;
          }
        }
      }
    }
    for (final hero in heroes) {
      if (hero.heroInfo.id != item.heroId) continue;
      for (final look in hero.looks) {
        if (look.name == item.skinName && look.sc.isNotEmpty) return look.sc;
      }
    }
    return item.skinSc;
  }

  /// Tries every known link to the file. Each result is checked against the
  /// checksum recorded in the catalog.
  Future<DownloadResult> _download(String sc, String path) async {
    final info = packageFor(sc);
    final blob = info?.blobSha ?? '';
    final sha = blob.isEmpty ? null : blob;
    final size = (info?.size ?? 0) > 0 ? info!.size : null;
    var result =
        await EngineService.downloadFile(sc, path, blobSha: sha, size: size);
    // Without a checksum another link could be a different file.
    for (final url in sha == null ? const <String>[] : info!.alt) {
      if (result.ok) break;
      result =
          await EngineService.downloadFile(url, path, blobSha: sha, size: size);
    }
    return result;
  }

  bool isFavorite(int heroId, String skinName) =>
      _favorites.any((f) => f.heroId == heroId && f.skinName == skinName);

  /// Saves [fav] at the end, or at [at] to put a removed one back.
  Future<void> addFavorite(Favorite fav, {int? at}) async {
    if (isFavorite(fav.heroId, fav.skinName)) return;
    _favorites = [..._favorites]
      ..insert((at ?? _favorites.length).clamp(0, _favorites.length), fav);
    notifyListeners();
    await _saveList('favorites', _favorites.map((f) => f.toJson()));
  }

  Future<void> removeFavorite(Favorite fav) async {
    _favorites = _favorites
        .where((f) => f.heroId != fav.heroId || f.skinName != fav.skinName)
        .toList();
    notifyListeners();
    await _saveList('favorites', _favorites.map((f) => f.toJson()));
  }

  Future<void> _saveList(String key, Iterable<Object> items) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, jsonEncode(items.toList()));
  }

  static String _fileName(String name) =>
      name.replaceAll(RegExp(r'[^A-Za-z0-9._\-]'), '_');

  /// Where the package of [item] is kept. A skin's carries the start of its
  /// checksum, so a fixed package never meets the old file.
  Future<File> _zipFor(InjectedSkin item) async {
    final cache = await EngineService.cacheDir();
    await cache.create(recursive: true);
    if (item.extra.isNotEmpty) {
      return File('${cache.path}/${_fileName(item.extra)}.zip');
    }
    final blob = packageFor(_currentLink(item))?.blobSha ?? '';
    final tag = blob.length < 8 ? '' : '-${blob.substring(0, 8)}';
    final name = _fileName('${item.heroName}-${item.skinName}');
    return File('${cache.path}/$name$tag.zip');
  }

  Future<void> _deleteFile(File file) async {
    try {
      if (file.existsSync()) await file.delete();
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
      // Restoring one active skin may need another's package, maybe offline.
      final installed = _manifest.map((skin) => skin.cachedZip).toSet();
      var total = 0;
      for (final f in files) {
        final stale = now.difference(f.stat.modified).inDays > maxAgeDays ||
            f.file.path.endsWith('.tmp');
        if (!installed.contains(f.file.uri.pathSegments.last) &&
            (stale || total + f.stat.size > _maxCacheBytes)) {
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
    _notices.clear();
  }

  void _releaseOpLock() {
    final c = _opLock;
    _opLock = null;
    c?.complete();
    unawaited(cleanupCache());
  }

  void _updateActiveSkins() {
    _activeSkins = {
      for (final skin in _manifest)
        if (skin.extra.isEmpty) skin.heroId: skin.skinName
    };
    _outdatedSkins = [
      for (final skin in _manifest)
        if (_isOutdated(skin)) skin
    ];
  }

  /// The installed package carries the start of its checksum in its name, so a
  /// fixed package in the catalog is seen without any download.
  bool _isOutdated(InjectedSkin skin) {
    if (skin.extra.isNotEmpty || skin.cachedZip.isEmpty) return false;
    final info = packageFor(_currentLink(skin));
    if (info == null || !info.available || info.blobSha.length < 8) {
      return false;
    }
    return !skin.cachedZip.endsWith('-${info.blobSha.substring(0, 8)}.zip');
  }

  /// Installed skins with a newer package than the one in the game.
  List<InjectedSkin> get outdatedSkins => _outdatedSkins;

  bool isOutdatedSkin(int heroId, String skinName) => _outdatedSkins
      .any((fav) => fav.heroId == heroId && fav.skinName == skinName);

  Future<void> updateInstalledSkins() => _installAll(_outdatedSkins,
      doing: 'Updating installed skins', done: 'Updated');

  Map<int, String> get activeSkins => _activeSkins;

  bool isActiveSkin(int heroId, String skinName) =>
      _activeSkins[heroId] == skinName;

  /// One skin per hero: [selected], or of all saved ones the skin the hero
  /// wears, else the one saved last.
  List<Favorite> batchFavorites(Set<Favorite> selected) {
    final byHero = <int, Favorite>{};
    for (final favorite in _favorites) {
      final before = byHero[favorite.heroId];
      if (selected.isEmpty
          ? before == null || !isActiveSkin(before.heroId, before.skinName)
          : selected.contains(favorite)) {
        byHero[favorite.heroId] = favorite;
      }
    }
    return byHero.values.toList();
  }

  /// Names a skin or an extra in [OperationState.activeKey].
  static String skinKey(int heroId, String name) => '$heroId:$name';
  static String cosmeticKey(CosmeticCategory category, String title) =>
      '${category.id}|$title';

  /// What a tile needs of the operation, without rebuilding the others on
  /// every step. [finished] means it just ended well for this one.
  ({bool running, OperationState? progress, bool finished}) operationFor(
      String key) {
    final mine = _operation.activeKey == key;
    return (
      running: _operation.running,
      progress: mine && _operation.running ? _operation : null,
      finished: mine && _operation.outcome == OpOutcome.done,
    );
  }

  Future<File> _preparePackage(InjectedSkin item) async {
    final sc = _currentLink(item);
    if (sc.isEmpty) throw 'No download link for ${item.skinName}';
    final zip = await _zipFor(item);
    // Without a checksum to compare, the extra on the phone counts.
    if (item.extra.isNotEmpty &&
        (packageFor(sc)?.blobSha ?? '').isEmpty &&
        zip.existsSync() &&
        zip.lengthSync() > 0) {
      return zip;
    }
    final result = await _download(sc, zip.path);
    if (!result.ok) {
      throw 'Download failed for ${item.skinName}'
          '${result.error != null ? ': ${result.error}' : ''}';
    }
    return zip;
  }

  /// Like [_preparePackage], for a download nobody may be waiting for yet.
  Future<({File? zip, Object? error})> _tryPackage(InjectedSkin item) async {
    try {
      return (zip: await _preparePackage(item), error: null);
    } catch (error) {
      return (zip: null, error: error);
    }
  }

  /// Calls [onBytes] while [job] downloads [zip], from the size of the partial
  /// file the native side writes next to it.
  Future<T> _watchDownload<T>(
      File zip, Future<T> job, void Function(int bytes) onBytes) async {
    var ended = false;
    Future<void> watch() async {
      final start = '${zip.uri.pathSegments.last}.';
      while (!ended) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
        try {
          // A link that failed leaves its part behind: the newest one counts.
          FileStat? newest;
          await for (final file in zip.parent.list()) {
            final name = file.uri.pathSegments.last;
            if (name.startsWith(start) && name.endsWith('.part')) {
              final stat = await file.stat();
              if (newest == null || stat.modified.isAfter(newest.modified)) {
                newest = stat;
              }
            }
          }
          if (!ended && newest != null && newest.size > 0) onBytes(newest.size);
        } catch (_) {}
      }
    }

    unawaited(watch());
    try {
      return await job;
    } finally {
      ended = true;
    }
  }

  /// Downloads, checks and applies one skin or extra.
  Future<void> _installOne(
    InjectedSkin item, {
    int index = 0,
    int count = 1,
    Future<({File? zip, Object? error})>? prepared,
    VoidCallback? onPackageReady,
    bool saveHistory = true,
  }) async {
    void report(InstallStep step, {double within = 0, String? detail}) {
      final next = step.index + 1 < InstallStep.values.length
          ? InstallStep.values[step.index + 1].start
          : 1.0;
      _operation = OperationState(
        running: true,
        message: 'Installing ${item.skinName}',
        done: index,
        total: count,
        step: step,
        part: step.start + (next - step.start) * within.clamp(0.0, 1.0),
        detail: detail ?? step.label,
        activeKey: _keyOf(item),
      );
      notifyListeners();
    }

    report(InstallStep.preparing);
    final sc = _currentLink(item);
    if (sc.isEmpty) throw 'No download link for ${item.skinName}';
    final game = await _requireGame();
    if (!await _mayCloseGame()) throw const _Cancelled();

    final target = await _zipFor(item);
    final cached = await target.exists();
    final size = packageFor(sc)?.size ?? 0;
    Future<T> downloading<T>(Future<T> job) {
      report(InstallStep.downloading);
      return _watchDownload(target, job, (bytes) {
        report(InstallStep.downloading,
            within: size > 0 ? bytes / size : 0,
            detail: size > 0
                ? '${formatBytes(bytes)} of ${formatBytes(size)}'
                : '${formatBytes(bytes)} downloaded');
      });
    }

    final package = prepared ?? _tryPackage(item);
    final ready = cached ? await package : await downloading(package);
    if (ready.error != null) throw ready.error!;
    final zip = ready.zip!;
    onPackageReady?.call();

    await _withStage((stage) async {
      report(InstallStep.checking);
      final extracted = Directory('${stage.path}/new');
      Future<({List<String> files, String? patch})> extract() =>
          EngineService.stageSkin(zip.path, extracted.path);
      ({List<String> files, String? patch}) staged;
      try {
        staged = await extract();
      } on PlatformException {
        if (!cached) rethrow;
        if (await extracted.exists()) await extracted.delete(recursive: true);
        await _deleteFile(zip);
        await downloading(_preparePackage(item));
        report(InstallStep.checking);
        staged = await extract();
      }
      final patch = staged.patch == null
          ? <String, dynamic>{}
          : jsonDecode(staged.patch!) as Map<String, dynamic>;
      final patchFiles = patch['files'] as Map<String, dynamic>? ?? const {};
      if (staged.files.isEmpty && patchFiles.isEmpty) {
        throw 'Package has no usable files';
      }
      final installed = InjectedSkin(
        heroName: item.heroName,
        heroId: item.heroId,
        skinName: item.skinName,
        skinImage: item.skinImage,
        skinSc: sc,
        files: staged.files,
        patch: patch,
        cachedZip: zip.uri.pathSegments.last,
        extra: item.extra,
      );

      report(InstallStep.staging);
      await _closeGame();
      report(InstallStep.applying);
      await _applySkinChange(game, installed.slot, stage, installed);
      _addHistory(item, save: saveHistory);
    });
  }

  static String _keyOf(InjectedSkin item) =>
      item.extra.isNotEmpty ? item.extra : skinKey(item.heroId, item.skinName);

  static InjectedSkin _fromFavorite(Favorite fav) => InjectedSkin(
        heroName: fav.heroName,
        heroId: fav.heroId,
        skinName: fav.skinName,
        skinImage: fav.skinImage,
        skinSc: fav.skinSc,
      );

  Iterable<String> _skinPaths(InjectedSkin skin) =>
      [...skin.files, ...skin.patchFiles.keys];

  /// The cached package of an installed skin, downloaded again if evicted.
  /// Null when it cannot be had.
  Future<File?> _packageOf(InjectedSkin skin) async {
    try {
      final zip = await _installedZip(skin);
      if (await zip.exists()) return zip;
      return await _preparePackage(skin);
    } catch (_) {
      return null;
    }
  }

  Future<File> _installedZip(InjectedSkin skin) async {
    if (skin.cachedZip.isNotEmpty &&
        !skin.cachedZip.contains(RegExp(r'[/\\]'))) {
      final dir = await EngineService.cacheDir();
      return File('${dir.path}/${skin.cachedZip}');
    }
    return _zipFor(skin);
  }

  /// 1.0.3 and older wrote Extras over the game files and kept only a mark.
  /// Lists what each marked item wrote, so those files are known to be ours.
  Future<List<(InjectedSkin, Map<String, int>)>> _unlistedExtras() async {
    final found = <(InjectedSkin, Map<String, int>)>[];
    for (final key in _injectedCosmetics) {
      if (_manifest.any((skin) => skin.extra == key)) continue;
      final split = key.indexOf('|');
      final category = CosmeticCategory.values
          .where((c) => c.id == key.substring(0, split < 0 ? 0 : split))
          .firstOrNull;
      if (category == null) continue;
      final title = key.substring(split + 1);
      final sc =
          cosmetics(category).where((c) => c.title == title).firstOrNull?.sc ??
              '';
      try {
        final zip = await _zipFor(InjectedSkin(extra: key));
        if (!zip.existsSync() &&
            (sc.isEmpty || !(await _download(sc, zip.path)).ok)) {
          continue;
        }
        final sizes = {
          for (final (path, size)
              in await EngineService.listZipEntries(zip.path))
            if (size > 0) path: size
        };
        if (sizes.isEmpty) continue;
        found.add((
          InjectedSkin(
            heroName: category.label,
            skinName: title,
            skinSc: sc,
            files: sizes.keys.toList(),
            cachedZip: zip.uri.pathSegments.last,
            extra: key,
          ),
          sizes
        ));
      } catch (_) {
        // No package: its mark stays as it was.
      }
    }
    return found;
  }

  /// The game's list of what its shared pack holds. A name on it is loaded from
  /// the pack, so a skin file of that name is never read.
  static const _packList = 'Art/android/Unity5Resource.ini';

  /// [list] without the model records (`_`, name, `2`) of [names], which are
  /// lower case. The game then loads those from their own files.
  static String _unpackedList(String list, Set<String> names) {
    final lines = list.split('\r\n');
    final kept = <String>[];
    for (var i = 0; i < lines.length; i++) {
      if (i + 2 < lines.length &&
          lines[i] == '_' &&
          lines[i + 2] == '2' &&
          names.contains(lines[i + 1].toLowerCase())) {
        i += 2;
      } else {
        kept.add(lines[i]);
      }
    }
    return kept.join('\r\n');
  }

  static String? _modelName(String path) =>
      path.startsWith('Art/android/') && path.endsWith('.unity3d')
          ? path.split('/').last.replaceFirst('.unity3d', '').toLowerCase()
          : null;

  /// The only way skins and Extras change game files. [incoming] takes the
  /// place of [slot]; without it the slot is restored.
  Future<void> _applySkinChange(GameTarget game, String slot, Directory stage,
      InjectedSkin? incoming) async {
    final installed = <InjectedSkin>[];
    for (final skin in _manifest) {
      if (_skinPaths(skin).isNotEmpty) {
        installed.add(skin);
        continue;
      }
      final zip = await _packageOf(skin);
      final files = zip != null
          ? (await EngineService.listZipEntries(zip.path))
              .where((entry) => entry.$2 > 0)
              .map((entry) => entry.$1)
              .toList()
          : <String>[];
      if (files.isEmpty && skin.slot == slot) {
        throw StateError(
            'The older install has no file list or cached package');
      }
      installed.add(InjectedSkin(
        heroName: skin.heroName,
        heroId: skin.heroId,
        skinName: skin.skinName,
        skinImage: skin.skinImage,
        skinSc: skin.skinSc,
        files: files,
        patch: skin.patch,
        cachedZip: skin.cachedZip,
        extra: skin.extra,
      ));
    }
    final unlisted = await _unlistedExtras();
    for (final (extra, sizes) in unlisted) {
      final shared = installed.expand(_skinPaths).toSet();
      final both = extra.files.where(shared.contains).toList();
      final prints = await EngineService.fileFingerprints(
          both.map((path) => '${game.assetsDir}/$path').toList());
      final covered = both.indexed
          .any((e) => !(prints[e.$1]?.startsWith('${sizes[e.$2]}:') ?? false));
      installed.insert(covered ? 0 : installed.length, extra);
    }
    final previous = installed.where((skin) => skin.slot == slot);
    if (incoming == null && slot.startsWith('x:') && previous.isEmpty) {
      _notices.add('Its files are unknown. Run Repair in the game to '
          'reset them.');
    }
    final next = [
      ...installed.where((skin) => skin.slot != slot),
      if (incoming != null) incoming,
    ];
    final originals = await EngineService.originalsDir();
    final index = File('${originals.path}/index.json');
    final saved = await index.exists()
        ? jsonDecode(await index.readAsString()) as Map<String, dynamic>
        : <String, dynamic>{};
    final orig = (saved['orig'] as List? ?? const []).cast<String>().toSet();
    final added = (saved['new'] as List? ?? const []).cast<String>().toSet();
    final written = Map<String, String>.from(saved['written'] as Map? ?? {});
    // Files an interrupted change may have left half applied. What is in them
    // now is ours, never a game update, so it must not be backed up.
    final dirty = (saved['dirty'] as List? ?? const []).cast<String>().toSet();
    final paths = {
      ...previous.expand(_skinPaths),
      if (incoming != null) ..._skinPaths(incoming),
      ...dirty,
      _packList,
    }.toList();
    final live = paths.map((p) => '${game.assetsDir}/$p').toList();
    final fingerprints = await EngineService.fileFingerprints(live);
    final current = Map<String, String?>.fromIterables(paths, fingerprints);
    // Never ours to add when the game has none.
    if (current[_packList] == null) paths.remove(_packList);
    final previouslyInstalled = installed.expand(_skinPaths).toSet();
    final refreshedPaths = <String>{};
    // A file still the size an unlisted Extra wrote is that Extra's, not an
    // update of the game.
    for (final (_, sizes) in unlisted) {
      for (final path in paths) {
        final fingerprint = current[path];
        if (fingerprint != null &&
            written.containsKey(path) &&
            fingerprint.startsWith('${sizes[path]}:')) {
          written[path] = fingerprint;
        }
      }
    }

    String indexJson() => jsonEncode({
          'orig': orig.toList(),
          'new': added.toList(),
          'written': written,
          if (dirty.isNotEmpty) 'dirty': dirty.toList(),
        });

    Future<void> saveIndex([String? json]) async {
      await originals.create(recursive: true);
      final temp = File('${index.path}.tmp');
      await temp.writeAsString(json ?? indexJson(), flush: true);
      await temp.rename(index.path);
    }

    final backups = <String>{};
    for (final path in paths) {
      final refreshed = !dirty.contains(path) &&
          written.containsKey(path) &&
          current[path] != null &&
          written[path] != current[path];
      if (refreshed) refreshedPaths.add(path);
      final known = orig.contains(path) ||
          added.contains(path) ||
          written.containsKey(path) ||
          previouslyInstalled.contains(path);
      if (!refreshed && known) continue;
      if (current[path] == null) {
        orig.remove(path);
        added.add(path);
      } else {
        backups.add(path);
      }
      written.remove(path);
    }
    final copied = await EngineService.copyFiles(
        backups.map((path) => '${game.assetsDir}/$path').toList(),
        backups.map((path) => '${originals.path}/$path').toList());
    for (final (index, path) in backups.indexed) {
      if (index >= copied.length || !copied[index]) {
        throw StateError('Could not back up $path');
      }
      orig.add(path);
      added.remove(path);
    }
    await saveIndex();

    final writes = <String, String>{};
    final deletes = <String>{};
    final released = <String>{};
    // Released files that still hold a skin because nothing backed them up.
    final lost = <String>{};
    final patched = '${stage.path}/patched';
    final fallback = '${stage.path}/fallback';
    final replays = <InjectedSkin, List<String>>{};

    var copies = 0;
    Future<String?> copyOf(InjectedSkin skin, String path) async {
      if (identical(skin, incoming)) return '${stage.path}/new/$path';
      final zip = await _packageOf(skin);
      if (zip == null) return null;
      final target = '${stage.path}/whole/${copies++}';
      try {
        final staged =
            await EngineService.stageSkin(zip.path, target, files: [path]);
        return staged.files.contains(path) ? '$target/$path' : null;
      } on PlatformException {
        return null;
      }
    }

    for (final path in paths) {
      if (path == _packList) continue;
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
        final output = '$patched/$path';
        // Another owner replaced the whole file: the patches go on top of it.
        final whole = owners
            .where((skin) =>
                skin.files.contains(path) && !skin.patchFiles.containsKey(path))
            .lastOrNull;
        if (whole != null) {
          final base = await copyOf(whole, path);
          if (base == null) {
            _notices.add('Some files of ${whole.skinName} went back to '
                'default. Reinstall it.');
          } else if (await EngineService.patchAtlas(base, output, runs)) {
            writes[path] = output;
            continue;
          } else if (identical(whole, winner)) {
            writes[path] = base;
            continue;
          }
        }
        if (!orig.contains(path)) continue;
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
        final oldOwners = installed.where(owns);
        if (identical(winner, oldOwners.lastOrNull) &&
            !oldOwners.any((skin) => skin.patchFiles.containsKey(path)) &&
            current[path] != null &&
            !dirty.contains(path) &&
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
        if (current[path] != null &&
            !orig.contains(path) &&
            !added.contains(path)) {
          lost.add(path);
        }
        released.add(path);
      }
    }

    if (lost.isNotEmpty) {
      // A restore that cannot put anything back must not report success.
      if (incoming == null &&
          slot.startsWith('h:') &&
          !previous
              .expand(_skinPaths)
              .any((path) => orig.contains(path) || added.contains(path))) {
        throw StateError('No original backup is available for ${lost.first}');
      }
      _notices.add('${lost.length} files had no backup. '
          'Run Repair in the game to reset them.');
    }

    var replayIndex = 0;
    for (final entry in replays.entries) {
      final target = '$fallback/${replayIndex++}';
      final zip = await _packageOf(entry.key);
      var available = <String>[];
      if (zip != null) {
        try {
          available = (await EngineService.stageSkin(zip.path, target,
                  files: entry.value))
              .files;
        } on PlatformException {
          // A damaged cached package cannot supply the old version.
        }
      }
      if (entry.value.any((path) => !available.contains(path))) {
        _notices.add('Some files of ${entry.key.skinName} went back to '
            'default. Reinstall it.');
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

    if (paths.contains(_packList)) {
      final original = '${originals.path}/$_packList';
      final list = latin1.decode(await File(original).readAsBytes());
      final packed = list.toLowerCase().split('\r\n').toSet();
      final candidates = next
          .expand((skin) => skin.files)
          .where((path) => packed.contains(_modelName(path)))
          .toSet()
          .toList();
      final prints = await EngineService.fileFingerprints(
          candidates.map((path) => '${game.assetsDir}/$path').toList());
      // A name without its file must stay on the list, or nothing loads.
      final names = {
        for (final (i, path) in candidates.indexed)
          if (writes.containsKey(path) ||
              (prints[i] != null && !deletes.contains(path)))
            _modelName(path)!,
      };
      final unpacked = _unpackedList(list, names);
      if (unpacked != list) {
        final output = File('$patched/$_packList');
        await output.parent.create(recursive: true);
        await output.writeAsBytes(latin1.encode(unpacked), flush: true);
        writes[_packList] = output.path;
      } else {
        // A backup made just now is what the game already holds.
        if (!backups.contains(_packList)) writes[_packList] = original;
        released.add(_packList);
      }
    }

    final changed = [...writes.keys, ...deletes];
    final existing = changed.where((path) => current[path] != null).toList();
    final rollback = '${stage.path}/rollback';
    // A backup made in this operation already holds the live bytes. Only
    // previously backed-up paths need a separate copy of their live version.
    final needsSnapshot =
        existing.where((path) => !backups.contains(path)).toList();
    final backedUp = await EngineService.copyFiles(
        needsSnapshot.map((path) => '${game.assetsDir}/$path').toList(),
        needsSnapshot.map((path) => '$rollback/$path').toList());
    if (backedUp.length != needsSnapshot.length || backedUp.any((ok) => !ok)) {
      throw StateError('Game files changed during preparation');
    }

    final clean = indexJson();
    if (changed.isNotEmpty) {
      dirty.addAll(changed);
      await saveIndex();
    }

    try {
      final done = await EngineService.copyFiles(writes.values.toList(),
          writes.keys.map((path) => '${game.assetsDir}/$path').toList());
      if (done.any((ok) => !ok)) {
        throw StateError('A staged skin file is missing');
      }
      await EngineService.deleteFiles(
          deletes.map((path) => '${game.assetsDir}/$path').toList());
      final updated = await EngineService.fileFingerprints(
          writes.keys.map((path) => '${game.assetsDir}/$path').toList());
      for (final (i, path) in writes.keys.indexed) {
        final fingerprint = updated[i];
        if (fingerprint == null) {
          throw StateError('Could not read installed file $path');
        }
        written[path] = fingerprint;
      }
      for (final path in paths) {
        if (lost.contains(path)) {
          // Remembered, so it is never taken for an original later.
          written[path] = current[path]!;
        } else if (released.contains(path)) {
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
      await saveIndex();
    } catch (_) {
      final restored = await EngineService.copyFiles(
          existing
              .map((path) =>
                  '${backups.contains(path) ? originals.path : rollback}/$path')
              .toList(),
          existing.map((path) => '${game.assetsDir}/$path').toList());
      await EngineService.deleteFiles(changed
          .where((path) => current[path] == null)
          .map((path) => '${game.assetsDir}/$path')
          .toList());
      if (restored.length == existing.length && restored.every((ok) => ok)) {
        await saveIndex(clean);
      }
      rethrow;
    }
    _manifest = next;
    _updateActiveSkins();
    // Marks and manifest are two saves. Dying between them must leave the
    // item removable, so a mark goes first and comes last.
    final mark = slot.startsWith('x:') ? slot.substring(2) : null;
    if (mark != null && incoming == null) {
      _injectedCosmetics = {..._injectedCosmetics}..remove(mark);
      await _saveInjectedCosmetics();
    }
    await _saveManifest();
    if (mark != null && incoming != null) {
      _injectedCosmetics = {..._injectedCosmetics, mark};
      await _saveInjectedCosmetics();
    }
    // Only after the manifest: until then the index must still cover them.
    orig.removeAll(released);
    added.removeAll(released);
    dirty.clear();
    await saveIndex();
    for (final path in released) {
      await _deleteFile(File('${originals.path}/$path'));
    }
    notifyListeners();
  }

  Future<void> _restore(String slot, String name, String key) =>
      _run('Restoring $name', () async {
        final game = await _requireGame();
        await _closeGame();
        await _withStage((stage) => _applySkinChange(game, slot, stage, null));
        return 'Restored $name';
      }, key: key);

  /// Puts back the game files the skin replaced.
  Future<void> restoreSkin(int heroId, String skinName) async {
    if (!isActiveSkin(heroId, skinName)) return;
    await _restore('h:$heroId', skinName, skinKey(heroId, skinName));
  }

  Future<void> restoreCosmetic(
      CosmeticCategory category, CosmeticItem item) async {
    if (!isCosmeticInjected(category, item.title)) return;
    final key = cosmeticKey(category, item.title);
    await _restore('x:$key', item.title, key);
  }

  Future<void> _install(InjectedSkin item) =>
      _run('Installing ${item.skinName}', () async {
        await _installOne(item);
        return 'Installed ${item.skinName}';
      }, key: _keyOf(item), total: 1);

  Future<void> injectSkin(Favorite fav) => _install(_fromFavorite(fav));

  Future<void> injectCosmetic(CosmeticCategory category, CosmeticItem item) =>
      _install(_fromCosmetic(category, item));

  static InjectedSkin _fromCosmetic(
          CosmeticCategory category, CosmeticItem item) =>
      InjectedSkin(
        heroName: category.label,
        skinName: item.title,
        skinSc: item.sc,
        extra: cosmeticKey(category, item.title),
      );

  Future<void> injectAllFavorites({Set<Favorite> selected = const {}}) async {
    final all = batchFavorites(selected);
    final fresh = all
        .where((f) =>
            !isActiveSkin(f.heroId, f.skinName) ||
            isOutdatedSkin(f.heroId, f.skinName))
        .toList();
    final reinstall = fresh.isEmpty;
    final pending = reinstall ? all : fresh;
    await _installAll(pending.map(_fromFavorite).toList(),
        skipped: all.length - pending.length,
        doing:
            reinstall ? 'Reinstalling saved skins' : 'Installing saved skins',
        done: reinstall ? 'Reinstalled' : 'Installed');
  }

  /// For after the game reverted its files: clears its repair markers and
  /// installs everything that is active again.
  Future<void> advancedRestore() => _installAll(_restoreTargets(),
          doing: 'Restoring active items', done: 'Restored', before: () async {
        final game = await _requireGame();
        await _closeGame();
        await EngineService.clearRepairMarkers(game.assetsDir, game.dataDir);
      });

  Future<void> _installAll(List<InjectedSkin> pending,
      {required String doing,
      required String done,
      int skipped = 0,
      Future<void> Function()? before}) async {
    if (pending.isEmpty) return;

    await _run(doing, () async {
      Future<({File? zip, Object? error})>? ahead;
      final historyBefore = _history;
      final failures = <String>[];
      try {
        if (!await _mayCloseGame()) throw const _Cancelled();
        await before?.call();
        for (var i = 0; i < pending.length; i++) {
          final prepared = ahead;
          ahead = null;
          try {
            await _installOne(pending[i],
                index: i,
                count: pending.length,
                prepared: prepared,
                saveHistory: false, onPackageReady: () {
              if (i + 1 < pending.length) ahead = _tryPackage(pending[i + 1]);
            });
          } on _Cancelled {
            rethrow;
          } catch (e) {
            failures.add('${pending[i].skinName}: ${_msg(e)}');
          }
        }
      } finally {
        await ahead;
        if (!identical(_history, historyBefore)) unawaited(_saveHistory());
      }
      const show = 8;
      final list = [
        ...failures.take(show),
        if (failures.length > show) '...and ${failures.length - show} more',
      ].join('\n');
      final ok = pending.length - failures.length;
      if (ok == 0) throw list;
      return [
        [
          '$done $ok',
          if (skipped > 0) '$skipped already active',
          if (failures.isNotEmpty) '${failures.length} failed',
        ].join(', '),
        if (failures.isNotEmpty) list,
      ].join('\n');
    }, total: pending.length);
  }

  /// Everything installed that can be downloaded, once per slot.
  List<InjectedSkin> _restoreTargets() => {
        // Extras from 1.0.3 and older are only known by their mark.
        for (final category in CosmeticCategory.values)
          for (final item in cosmetics(category))
            if (item.sc.isNotEmpty && isCosmeticInjected(category, item.title))
              cosmeticKey(category, item.title): _fromCosmetic(category, item),
        for (final item in _manifest)
          if (_currentLink(item).isNotEmpty)
            item.extra.isEmpty ? item.slot : item.extra: item
      }.values.toList();

  Future<void> _saveManifest() =>
      _saveList('injected_manifest', _manifest.map((m) => m.toJson()));

  List<History> get history => _history;

  void _addHistory(InjectedSkin item, {bool save = true}) {
    _history = [
      History(
          heroName: item.heroName,
          skinName: item.skinName,
          timestamp: DateTime.now().millisecondsSinceEpoch),
      ..._history.where(
          (h) => !(h.heroName == item.heroName && h.skinName == item.skinName)),
    ].take(200).toList();
    if (save) unawaited(_saveHistory());
  }

  Future<void> clearHistory() async {
    _history = [];
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('history');
  }

  Future<void> _saveHistory() =>
      _saveList('history', _history.map((h) => h.toJson()));

  Future<void> _saveInjectedCosmetics() => _saveList(
      'injected_cosmetics', _injectedCosmetics.map((k) => {'key': k}));

  String _msg(Object e) => e.toString().replaceFirst('Exception: ', '');
}
