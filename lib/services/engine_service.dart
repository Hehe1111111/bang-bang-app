import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../models/models.dart';

class DownloadResult {
  final bool ok;
  final String? error;

  const DownloadResult({required this.ok, this.error});
}

class EngineService {
  EngineService._();

  static const _channel = MethodChannel('app.bangbang/engine');
  static const _lifecycleChannel = EventChannel('app.bangbang/lifecycle');

  static Stream<String> get onResume => _lifecycleChannel
      .receiveBroadcastStream()
      .map((e) => e as String);

  static Future<GameTarget?> findGame() async {
    final result =
        await _channel.invokeMethod<Map<dynamic, dynamic>>('findGame');
    return result == null ? null : GameTarget.fromMap(result);
  }

  static Future<bool> storageGranted() async {
    final result = await _channel.invokeMethod<bool>('storageGranted');
    return result ?? false;
  }

  static Future<void> openStorageSettings() async {
    await _channel.invokeMethod<void>('openStorageSettings');
  }

  static Future<String> shizukuState() async {
    final result = await _channel.invokeMethod<String>('shizukuState');
    return result ?? 'unavailable';
  }

  static Future<String> shizukuDetail() async =>
      await _channel.invokeMethod<String>('shizukuDetail') ?? '';

  static Future<void> requestShizukuPermission() async {
    await _channel.invokeMethod<void>('requestShizukuPermission');
  }

  static Future<void> bindShizuku() async {
    await _channel.invokeMethod<void>('bindShizuku');
  }

  static Future<DownloadResult> downloadFile(String url, String path,
      {String? blobSha}) async {
    try {
      final result = await _channel
          .invokeMethod<bool>('downloadFile', {
            'url': url,
            'path': path,
            'blobSha': blobSha,
          })
          .timeout(const Duration(minutes: 5));
      if (result == true) {
        return const DownloadResult(ok: true);
      }
      return const DownloadResult(ok: false, error: 'Native download returned false');
    } on PlatformException catch (e) {
      return DownloadResult(ok: false, error: e.message);
    } catch (e) {
      return DownloadResult(ok: false, error: e.toString());
    }
  }

  static Future<DownloadResult> unzip(String source, String target) async {
    try {
      final result = await _channel
          .invokeMethod<bool>(
            'unzip',
            {'source': source, 'target': target},
          )
          .timeout(const Duration(minutes: 5));
      if (result == true) {
        return const DownloadResult(ok: true);
      }
      return const DownloadResult(ok: false, error: 'Native unzip returned false');
    } on PlatformException catch (e) {
      return DownloadResult(ok: false, error: e.message);
    } catch (e) {
      return DownloadResult(ok: false, error: e.toString());
    }
  }

  static Future<bool> deleteFolder(String path) async {
    final result = await _channel.invokeMethod<bool>(
      'deleteFolder',
      {'path': path},
    );
    return result ?? false;
  }

  static Future<bool> deleteFiles(List<String> paths) async {
    if (paths.isEmpty) return true;
    final result = await _channel
        .invokeMethod<bool>('deleteFiles', {'paths': paths})
        .timeout(const Duration(minutes: 2));
    return result ?? false;
  }

  /// Copies src[i] to dst[i] (overwrite). An entry is false when its source
  /// does not exist.
  static Future<List<bool>> copyFiles(
      List<String> src, List<String> dst) async {
    if (src.isEmpty) return const [];
    final result = await _channel
        .invokeMethod<List<dynamic>>('copyFiles', {'src': src, 'dst': dst})
        .timeout(const Duration(minutes: 3));
    return (result ?? const []).map((e) => e == true).toList();
  }

  static Future<List<(String, int)>> listZipEntries(String path) async {
    final result = await _channel.invokeMethod<List<dynamic>>(
      'listZipEntries',
      {'path': path},
    );
    return (result ?? const []).map((e) {
      final pair = e as List<dynamic>;
      return (pair[0] as String, (pair[1] as num).toInt());
    }).toList();
  }

  static Future<void> clearRepairMarkers(
      String assetsDir, String dataDir) async {
    await _channel.invokeMethod<void>(
      'clearRepairMarkers',
      {'assetsDir': assetsDir, 'dataDir': dataDir},
    );
  }

  static Future<bool> gameRunning() async =>
      await _channel.invokeMethod<bool>('gameRunning') ?? false;

  static Future<bool> stopGame() async =>
      await _channel.invokeMethod<bool>('stopGame') ?? false;

  static Future<bool> openGame() async =>
      await _channel.invokeMethod<bool>('openGame') ?? false;

  static Future<String> appVersion() async =>
      await _channel.invokeMethod<String>('appVersion') ?? '';

  /// Backups of the game's own files that skin packages overwrite.
  static Future<Directory> originalsDir() async {
    final base = await getExternalStorageDirectory();
    return Directory(
        '${base?.path ?? '/storage/emulated/0/Android/data/app.bangbang/files'}/bb_originals');
  }

  static Future<Directory> cacheDir() async {
    final base = await getExternalStorageDirectory();
    return Directory(
        '${base?.path ?? '/storage/emulated/0/Android/data/app.bangbang/files'}/skin_cache');
  }
}
