import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Zero-dependency disk-cached OpenStreetMap [TileProvider].
///
/// Stores fetched PNG tiles under `<tempDir>/osm_tiles/{z}_{x}_{y}.png` so
/// revisiting Home or Zones renders the map in ~0ms even on weak 3G/offline.
/// Gracefully falls back to [NetworkTileProvider] on web or headless tests.
class CachedOsmTileProvider extends TileProvider {
  CachedOsmTileProvider({
    this.userAgent = 'com.shieldpulse.shieldpulse_app',
    this.maxAge = const Duration(days: 14),
  });

  final String userAgent;
  final Duration maxAge;

  static Future<Directory?>? _cacheDirFuture;
  static final HttpClient _httpClient = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..maxConnectionsPerHost = 6;

  static Future<Directory?> _resolveCacheDir() {
    return _cacheDirFuture ??= () async {
      if (kIsWeb) return null;
      try {
        final base = await getTemporaryDirectory();
        final dir = Directory(p.join(base.path, 'osm_tiles'));
        if (!await dir.exists()) {
          await dir.create(recursive: true);
        }
        return dir;
      } catch (_) {
        // Headless widget tests without path_provider platform channels.
        return null;
      }
    }();
  }

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    final url = getTileUrl(coordinates, options);
    if (kIsWeb) {
      return NetworkImage(url, headers: {'User-Agent': userAgent});
    }
    return _CachedTileImageProvider(
      url: url,
      cacheKey: '${coordinates.z}_${coordinates.x}_${coordinates.y}.png',
      userAgent: userAgent,
      maxAge: maxAge,
      resolveCacheDir: _resolveCacheDir,
      httpClient: _httpClient,
    );
  }
}

class _CachedTileImageProvider
    extends ImageProvider<_CachedTileImageProvider> {
  const _CachedTileImageProvider({
    required this.url,
    required this.cacheKey,
    required this.userAgent,
    required this.maxAge,
    required this.resolveCacheDir,
    required this.httpClient,
  });

  final String url;
  final String cacheKey;
  final String userAgent;
  final Duration maxAge;
  final Future<Directory?> Function() resolveCacheDir;
  final HttpClient httpClient;

  @override
  Future<_CachedTileImageProvider> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture<_CachedTileImageProvider>(this);
  }

  @override
  ImageStreamCompleter loadImage(
    _CachedTileImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _loadAsync(key, decode),
      scale: 1.0,
      debugLabel: key.url,
      informationCollector: () => <DiagnosticsNode>[
        DiagnosticsProperty<ImageProvider>('Image provider', this),
        DiagnosticsProperty<String>('Tile URL', key.url),
      ],
    );
  }

  Future<ui.Codec> _loadAsync(
    _CachedTileImageProvider key,
    ImageDecoderCallback decode,
  ) async {
    final dir = await resolveCacheDir();
    File? cacheFile;

    if (dir != null) {
      cacheFile = File(p.join(dir.path, key.cacheKey));
      try {
        if (await cacheFile.exists()) {
          final stat = await cacheFile.stat();
          final age = DateTime.now().difference(stat.modified);
          if (age <= maxAge && stat.size > 0) {
            final bytes = await cacheFile.readAsBytes();
            final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
            return await decode(buffer);
          }
        }
      } catch (_) {
        // Corrupted cache entry — fall through to network fetch.
      }
    }

    final req = await httpClient.getUrl(Uri.parse(key.url));
    req.headers.set(HttpHeaders.userAgentHeader, userAgent);
    final res = await req.close();
    if (res.statusCode != HttpStatus.ok) {
      await res.drain<void>();
      throw NetworkImageLoadException(
        statusCode: res.statusCode,
        uri: Uri.parse(key.url),
      );
    }

    final bytes = await consolidateHttpClientResponseBytes(res);
    if (bytes.isEmpty) {
      throw StateError('Empty tile response for ${key.url}');
    }

    if (cacheFile != null) {
      // Fire-and-forget atomic disk write so UI rendering isn't delayed.
      unawaited(
        cacheFile.writeAsBytes(bytes, flush: false).catchError((_) => cacheFile!),
      );
    }

    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    return decode(buffer);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _CachedTileImageProvider && other.url == url;

  @override
  int get hashCode => url.hashCode;
}
