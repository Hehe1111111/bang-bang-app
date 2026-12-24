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
  List<Favorite> _outdatedSkins = const [];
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
    _updateActiveSkins();
    _history = _decodeList(prefs.getString('history'))
        .map((e) => History.fromJson(e))
        .toList();
    _injectedCosmetics = _decodeList(prefs.getString('injected_cosmetics'))
        .map((e) => e['key'] as String? ?? '')
        .where((k) => k.isNotEmpty && !k.startsWith('newly|'))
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
      if (_operation.running) return;
      _operation = const OperationState(
          running: true, message: 'Cleaning up an interrupted install');
      notifyListeners();
      await _acquireOpLock();
      try {
        final stage = await EngineService.skinStage();
        try {
          await _applySkinChange(game, '', stage, null);
          _finishSingle('Cleaned up an interrupted install');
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
  /// whatever the current catalog offers for the same skin.
  String _currentLink(Favorite fav) {
    for (final h in heroes) {
      if (h.heroInfo.id != fav.heroId) continue;
      for (final t in h.transforms) {
        if (t.label == fav.skinName && t.sc.isNotEmpty) return t.sc;
      }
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

  Future<void> addFavorite(
      HeroEntry hero, String skinName, String image, String sc) async {
    if (isFavorite(hero.heroInfo.id, skinName)) return;
    _favorites = [
      ..._favorites.where((f) => f.heroId != hero.heroInfo.id),
      Favorite(
        heroName: hero.heroInfo.name,
        heroId: hero.heroInfo.id,
        skinName: skinName,
        skinImage: image,
        skinSc: sc,
      ),
    ];
    notifyListeners();
    await _saveFavorites();
  }

  Future<void> removeFavorite(int heroId, String skinName) async {
    _favorites = _favorites
        .where((f) => f.heroId != heroId || f.skinName != skinName)
        .toList();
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

  String _safeName(Favorite fav) => '${fav.heroName}-${fav.skinName}'
      .replaceAll(RegExp(r'[^A-Za-z0-9._\-]'), '_');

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

  static const int _injectStepCount = 5;

  void _updateActiveSkins() {
    _activeSkins = {
      for (final skin in _manifest)
        if (skin.extra.isEmpty) skin.heroId: skin.skinName
    };
    _outdatedSkins = [
      for (final skin in _manifest)
        if (_isOutdated(skin)) _asFavorite(skin)
    ];
  }

  /// The installed package carries the start of its checksum in its name, so a
  /// fixed package in the catalog is seen without any download.
  bool _isOutdated(InjectedSkin skin) {
    if (skin.extra.isNotEmpty || skin.cachedZip.isEmpty) return false;
    final info = packageFor(_currentLink(_asFavorite(skin)));
    if (info == null || !info.available || info.blobSha.length < 8) {
      return false;
    }
    return !skin.cachedZip.endsWith('-${info.blobSha.substring(0, 8)}.zip');
  }

  /// Installed skins with a newer package than the one in the game.
  List<Favorite> get outdatedSkins => _outdatedSkins;

  bool isOutdatedSkin(int heroId, String skinName) => _outdatedSkins
      .any((fav) => fav.heroId == heroId && fav.skinName == skinName);

  Future<void> updateInstalledSkins() => _installAll(_outdatedSkins, 0,
      doing: 'Updating installed skins', done: 'Updated');

  Map<int, String> get activeSkins => _activeSkins;

  bool isActiveSkin(int heroId, String skinName) =>
      _activeSkins[heroId] == skinName;

  List<Favorite> batchFavorites(Set<Favorite> selected) {
    final byHero = <int, Favorite>{};
    for (final favorite in _favorites) {
      if (selected.isEmpty || selected.contains(favorite)) {
        byHero[favorite.heroId] = favorite;
      }
    }
    return byHero.values.toList();
  }

  /// Changes shared by a tile, without rebuilding inactive rows on every step.
  ({bool running, OperationState? progress}) skinOperation(
          int heroId, String name) =>
      (
        running: _operation.running,
        progress: _operation.activeKey == '$heroId:$name' && _operation.running
            ? _operation
            : null,
      );

  Future<File> _preparePackage(Favorite fav) async {
    final sc = _currentLink(fav);
    if (sc.isEmpty) throw 'No download URL for ${fav.skinName}';
    final zip = await _cachedZip(fav);
    final result = await _download(sc, zip.path);
    if (!result.ok) {
      throw 'Download failed for ${fav.skinName}'
          '${result.error != null ? ': ${result.error}' : ''}';
    }
    return zip;
  }

  Future<void> _injectFavorite(
    Favorite fav, {
    required int index,
    required int count,
    Future<({File? zip, Object? error})>? prepared,
    VoidCallback? onPackageReady,
    bool saveHistory = true,
  }) async {
    final key = '${fav.heroId}:${fav.skinName}';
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

    final cached = await (await _cachedZip(fav)).exists();
    report(1, cached ? 'Checking cached skin' : 'Downloading skin');
    final ready = await prepared;
    if (ready?.error != null) throw ready!.error!;
    final zip = ready?.zip ?? await _preparePackage(fav);
    onPackageReady?.call();
    final stage = await EngineService.skinStage();

    try {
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
        await _deleteCachedZip(zip);
        await _preparePackage(fav);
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
      await _applySkinChange(game, installed.slot, stage, installed);
      _addHistory(fav, save: saveHistory);
    } finally {
      try {
        await stage.delete(recursive: true);
      } catch (_) {}
    }
  }

  Iterable<String> _skinPaths(InjectedSkin skin) =>
      [...skin.files, ...skin.patchFiles.keys];

  Favorite _asFavorite(InjectedSkin skin) => Favorite(
        heroName: skin.heroName,
        heroId: skin.heroId,
        skinName: skin.skinName,
        skinImage: skin.skinImage,
        skinSc: skin.skinSc,
      );

  /// The cached package of an installed skin, downloaded again if evicted.
  /// Null when it cannot be had.
  Future<File?> _packageOf(InjectedSkin skin) async {
    try {
      final zip = await _installedZip(skin);
      if (await zip.exists()) return zip;
      return await _preparePackage(_asFavorite(skin));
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
    return _cachedZip(_asFavorite(skin));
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
        final zip = await _cosmeticZip(category, title);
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

  Future<File> _cosmeticZip(CosmeticCategory category, String title) async {
    final cache = await EngineService.cacheDir();
    await cache.create(recursive: true);
    return File('${cache.path}/${category.id}_${_sanitizeFileName(title)}.zip');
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

  Future<void> restoreSkin(int heroId, String skinName) async {
    if (_operation.running) return;
    final skin = _manifest
        .where((item) => item.slot == 'h:$heroId' && item.skinName == skinName)
        .lastOrNull;
    if (skin == null) return;
    _operation = OperationState(
        running: true,
        message: 'Restoring ${skin.skinName}',
        activeKey: '$heroId:$skinName');
    notifyListeners();
    await _acquireOpLock();
    try {
      final game = await EngineService.findGame();
      if (game == null) throw 'Mobile Legends is not installed';
      await _closeGame();
      final stage = await EngineService.skinStage();
      try {
        await _applySkinChange(game, skin.slot, stage, null);
        _finishSingle('Restored ${skin.skinName}');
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
      message: [message, ..._notices].join('\n'),
      done: 1,
      total: 1,
      step: _injectStepCount,
      stepTotal: _injectStepCount,
      stepLabel: 'Done',
    );
  }

  Future<void> injectSkin(
      HeroEntry hero, String skinName, String image, String sc) async {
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
        await _injectFavorite(
            Favorite(
              heroName: hero.heroInfo.name,
              heroId: hero.heroInfo.id,
              skinName: skinName,
              skinImage: image,
              skinSc: sc,
            ),
            index: 0,
            count: 1);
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
        await _injectFavorite(
            Favorite(
              heroName: hero.heroInfo.name,
              heroId: hero.heroInfo.id,
              skinName: label,
              skinImage: '',
              skinSc: sc,
            ),
            index: 0,
            count: 1);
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

  Future<void> injectAllFavorites({Set<Favorite> selected = const {}}) async {
    if (_operation.running) return;
    final all = batchFavorites(selected);
    if (all.isEmpty) return;
    final fresh = all
        .where((f) =>
            !isActiveSkin(f.heroId, f.skinName) ||
            isOutdatedSkin(f.heroId, f.skinName))
        .toList();
    final reinstall = fresh.isEmpty;
    final pending = reinstall ? all : fresh;
    await _installAll(pending, all.length - pending.length,
        doing:
            reinstall ? 'Reinstalling saved skins' : 'Installing saved skins',
        done: reinstall ? 'Reinstalled' : 'Installed');
  }

  Future<void> _installAll(List<Favorite> pending, int skipped,
      {required String doing, required String done}) async {
    if (_operation.running || pending.isEmpty) return;
    _operation = OperationState(
      running: true,
      message: doing,
      total: pending.length,
      stepTotal: _injectStepCount,
    );
    notifyListeners();

    Future<({File? zip, Object? error})> prepare(Favorite favorite) async {
      try {
        return (zip: await _preparePackage(favorite), error: null);
      } catch (error) {
        return (zip: null, error: error);
      }
    }

    Future<({File? zip, Object? error})>? ahead;
    final historyBefore = _history;
    await _acquireOpLock();
    try {
      if (!await _mayCloseGame()) throw const _Cancelled();
      final failures = <String>[];
      for (var i = 0; i < pending.length; i++) {
        final fav = pending[i];
        final prepared = ahead;
        ahead = null;
        try {
          await _injectFavorite(fav,
              index: i,
              count: pending.length,
              prepared: prepared,
              saveHistory: false, onPackageReady: () {
            if (i + 1 < pending.length) ahead = prepare(pending[i + 1]);
          });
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
        message: '$done $ok, skipped $skipped, failed ${failures.length}'
            '${failures.isNotEmpty ? '\n$shown$extra' : ''}'
            '${_notices.map((n) => '\n$n').join()}',
        done: ok,
        total: pending.length,
        step: _injectStepCount,
        stepTotal: _injectStepCount,
        stepLabel: 'Done',
      );
    } catch (e) {
      _operation = _failure(e);
    } finally {
      await ahead;
      if (!identical(_history, historyBefore)) unawaited(_saveHistory());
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
    for (final entry in _manifest.where((skin) => skin.extra.isEmpty)) {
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

  void _addHistory(Favorite fav, {bool save = true}) {
    _history = [
      History(
          heroName: fav.heroName,
          skinName: fav.skinName,
          timestamp: DateTime.now().millisecondsSinceEpoch),
      ..._history.where(
          (h) => !(h.heroName == fav.heroName && h.skinName == fav.skinName)),
    ].take(200).toList();
    if (save) unawaited(_saveHistory());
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
          running: false, message: 'Failed: no download URL for ${item.title}');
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
        final zip = await _cosmeticZip(category, item.title);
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
        final key = _cosmeticKey(category, item.title);
        final stage = await EngineService.skinStage();
        try {
          ({List<String> files, String? patch}) staged;
          try {
            staged =
                await EngineService.stageSkin(zip.path, '${stage.path}/new');
          } on PlatformException catch (e) {
            await _deleteFile(zip);
            throw 'Extraction failed for ${item.title}: ${e.message}';
          }
          final patch = staged.patch == null
              ? <String, dynamic>{}
              : jsonDecode(staged.patch!) as Map<String, dynamic>;
          if (staged.files.isEmpty && patch.isEmpty) {
            throw 'Package has no usable files';
          }
          await _closeGame();
          await _applySkinChange(
              game,
              'x:$key',
              stage,
              InjectedSkin(
                heroName: category.label,
                skinName: item.title,
                skinSc: item.sc,
                files: staged.files,
                patch: patch,
                cachedZip: zip.uri.pathSegments.last,
                extra: key,
              ));
        } finally {
          try {
            await stage.delete(recursive: true);
          } catch (_) {}
        }
        _finishSingle('Installed: ${item.title}');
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
    if (_operation.running || !_injectedCosmetics.contains(key)) return;
    _operation =
        OperationState(running: true, message: 'Removing ${item.title}');
    notifyListeners();
    await _acquireOpLock();
    try {
      final game = await EngineService.findGame();
      if (game == null) throw 'Mobile Legends is not installed';
      await _closeGame();
      final stage = await EngineService.skinStage();
      try {
        await _applySkinChange(game, 'x:$key', stage, null);
      } finally {
        try {
          await stage.delete(recursive: true);
        } catch (_) {}
      }
      _finishSingle('Removed: ${item.title}');
    } catch (e) {
      _operation = _failure(e);
    } finally {
      _releaseOpLock();
    }
    notifyListeners();
  }

  Future<void> _saveInjectedCosmetics() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'injected_cosmetics',
      jsonEncode(_injectedCosmetics.map((k) => {'key': k}).toList()),
    );
  }

  String _msg(Object e) => e.toString().replaceFirst('Exception: ', '');
}
