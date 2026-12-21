import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../models/catalog.dart';

/// Loads the skin catalog, keeping the APK's catalog as a freshness floor
/// for the default repository.
class CatalogApi {
  CatalogApi._();

  /// The GitHub repo that publishes the list. Public and read without an
  /// account. It holds links, not skin files.
  static const defaultSource = 'Hehe1111111/bang-bang';

  static final _repo = RegExp(r'^[A-Za-z0-9-]+/[A-Za-z0-9_.-]+$');

  /// The addresses for a source, best first, or none when it is not valid. A
  /// source is a GitHub repo (owner/name) or a direct https link to a list.
  /// For a repo the second address serves the same file from another host.
  static List<String> urlsFor(String source) {
    var s = source.trim();
    final link =
        RegExp(r'^https://github\.com/([^/]+/[^/]+?)(\.git)?/?$').firstMatch(s);
    if (link != null) s = link.group(1)!;
    if (_repo.hasMatch(s)) {
      return [
        'https://raw.githubusercontent.com/$s/main/dist/catalog-v2.json.gz',
        'https://cdn.jsdelivr.net/gh/$s@main/dist/catalog-v2.json.gz',
      ];
    }
    final uri = Uri.tryParse(s);
    return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty
        ? [s]
        : const [];
  }

  static const _asset = 'assets/catalog.json.gz';
  static const _timeout = Duration(seconds: 45);
  static final _defaultUrls = urlsFor(defaultSource);
  static final _bundled = _loadBundled();

  static bool _isDefaultRepo(List<String> urls) =>
      urls.length == 2 &&
      urls.first.toLowerCase() == _defaultUrls.first.toLowerCase();

  static Future<File> _cacheFile({bool fallback = false}) async {
    final directory = await getApplicationSupportDirectory();
    final filename =
        fallback ? 'catalog-v1-fallback.json.gz' : 'catalog-v2.json.gz';
    return File('${directory.path}/$filename');
  }

  static Catalog decode(List<int> gz, CatalogSource source) => Catalog.fromJson(
        jsonDecode(utf8.decode(gzip.decode(gz))) as Map<String, dynamic>,
        source,
      );

  static Catalog _decodeBundled(List<int> bytes) =>
      decode(bytes, CatalogSource.bundled);

  static Catalog _decodeLibrary(List<int> bytes) =>
      decode(bytes, CatalogSource.library);

  static Future<Catalog?> _readCache(File file) async {
    try {
      if (await file.exists()) {
        return await compute(_decodeLibrary, await file.readAsBytes());
      }
    } catch (_) {
      // A damaged cache must never block the app.
    }
    return null;
  }

  static Future<Catalog> _loadBundled() async {
    final data = await rootBundle.load(_asset);
    return compute(_decodeBundled,
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
  }

  static Future<Catalog?> _newestDefaultV2(Catalog? cached) async {
    try {
      final bundled = await _bundled;
      if (cached == null || cached.generated.isBefore(bundled.generated)) {
        return bundled;
      }
    } catch (_) {
      // A valid synced copy can still be used if the APK asset fails to load.
    }
    return cached;
  }

  static Future<Catalog> load({String source = defaultSource}) async {
    try {
      final modern = await _readCache(await _cacheFile());
      if (modern != null) {
        if (_isDefaultRepo(urlsFor(source))) {
          return await _newestDefaultV2(modern) ?? modern;
        }
        return modern;
      }
    } catch (_) {
      // The support directory may be unavailable.
    }
    final bundled = await _bundled;
    try {
      final fallback = await _readCache(await _cacheFile(fallback: true));
      if (fallback != null && !fallback.generated.isBefore(bundled.generated)) {
        return fallback;
      }
    } catch (_) {
      // The bundled fallback works offline.
    }
    return bundled;
  }

  /// Fetches the newest catalog and caches it. A catalog older than the one in
  /// use, such as a stale copy from the second address, is not kept.
  static Future<Catalog> sync(DateTime? current, String source) async {
    final urls = urlsFor(source);
    final isRepo = urls.length == 2;
    final isDefaultRepo = _isDefaultRepo(urls);
    var missingV2 = false;
    Object? error;
    for (final fallback in [false, true]) {
      if (fallback && !missingV2) break;
      for (final modernUrl in urls) {
        final url = fallback
            ? modernUrl.replaceFirst(
                '/dist/catalog-v2.json.gz', '/dist/catalog.json.gz')
            : modernUrl;
        try {
          final response = await http.get(Uri.parse(url)).timeout(_timeout);
          if (response.statusCode != 200) {
            if (isRepo &&
                !fallback &&
                modernUrl == urls.first &&
                response.statusCode == 404) {
              missingV2 = true;
            }
            throw 'Could not get new skins (HTTP ${response.statusCode})';
          }
          final catalog = await compute(_decodeLibrary, response.bodyBytes);
          final file = await _cacheFile(fallback: fallback);
          var baseline = current;
          if (isRepo && !fallback) {
            // Compare v2 catalogs independently of a v1 fallback's timestamp.
            final cached = await _readCache(file);
            baseline = isDefaultRepo
                ? (await _newestDefaultV2(cached))?.generated
                : cached?.generated;
          }
          if (baseline != null && catalog.generated.isBefore(baseline)) {
            return await load(source: source);
          }
          final tmp = File('${file.path}.tmp');
          await tmp.writeAsBytes(response.bodyBytes, flush: true);
          await tmp.rename(file.path);
          return catalog;
        } catch (e) {
          error ??= e;
        }
      }
    }
    throw error ?? 'The skin list address is not valid';
  }
}
