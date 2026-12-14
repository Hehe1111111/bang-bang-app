import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../models/catalog.dart';

/// Loads the skin catalog. Order: last synced copy, then the copy bundled in
/// the APK.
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
    final link = RegExp(r'^https://github\.com/([^/]+/[^/]+?)(\.git)?/?$')
        .firstMatch(s);
    if (link != null) s = link.group(1)!;
    if (_repo.hasMatch(s)) {
      return [
        'https://raw.githubusercontent.com/$s/main/dist/catalog.json.gz',
        'https://cdn.jsdelivr.net/gh/$s@main/dist/catalog.json.gz',
      ];
    }
    final uri = Uri.tryParse(s);
    return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty
        ? [s]
        : const [];
  }

  static const _asset = 'assets/catalog.json.gz';
  static const _timeout = Duration(seconds: 45);

  static Future<File> _cacheFile() async =>
      File('${(await getApplicationSupportDirectory()).path}/catalog.json.gz');

  static Catalog decode(List<int> gz, CatalogSource source) =>
      Catalog.fromJson(
        jsonDecode(utf8.decode(gzip.decode(gz))) as Map<String, dynamic>,
        source,
      );

  static Future<Catalog> load() async {
    final data = await rootBundle.load(_asset);
    final bundled = decode(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        CatalogSource.bundled);
    try {
      final file = await _cacheFile();
      if (await file.exists()) {
        final synced = decode(await file.readAsBytes(), CatalogSource.library);
        // An app update may ship a newer catalog than the last sync.
        if (!synced.generated.isBefore(bundled.generated)) return synced;
      }
    } catch (_) {
      // A damaged cache must never block the app; the bundled copy is complete.
    }
    return bundled;
  }

  /// Fetches the newest catalog and caches it. A catalog older than the one in
  /// use, such as a stale copy from the second address, is not kept.
  static Future<Catalog> sync(DateTime? current, String source) async {
    Object? error;
    for (final url in urlsFor(source)) {
      try {
        final response = await http.get(Uri.parse(url)).timeout(_timeout);
        if (response.statusCode != 200) {
          throw 'Could not get new skins (HTTP ${response.statusCode})';
        }
        final catalog = decode(response.bodyBytes, CatalogSource.library);
        if (current != null && catalog.generated.isBefore(current)) {
          return await load();
        }
        final file = await _cacheFile();
        final tmp = File('${file.path}.tmp');
        await tmp.writeAsBytes(response.bodyBytes, flush: true);
        await tmp.rename(file.path);
        return catalog;
      } catch (e) {
        error ??= e;
      }
    }
    throw error ?? 'The skin list address is not valid';
  }
}
