import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// [cacheKey] names the saved copy when the address changes over time (chat photos come by
/// temporary links): the photo is downloaded once and found again under the same key.
ImageProvider photoProvider(String url, {String? cacheKey}) => CachedPhoto(url, cacheKey: cacheKey);

/// A photo from the server, kept on the phone after the first download. Photo names on the
/// server are random and never reused, so a saved copy never goes stale and opens without internet.
@immutable
class CachedPhoto extends ImageProvider<CachedPhoto> {
  const CachedPhoto(this.url, {this.cacheKey});

  final String url;
  final String? cacheKey;

  String get _key => cacheKey ?? url;

  @override
  Future<CachedPhoto> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(CachedPhoto key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1, debugLabel: url);

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    final bytes = await PhotoDiskCache.instance.bytes(url, key: cacheKey);
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  @override
  bool operator ==(Object other) => other is CachedPhoto && other._key == _key;

  @override
  int get hashCode => _key.hashCode;
}

/// Photos in the app's cache folder. Android may clear it when space runs out; we also keep it
/// under ~120 MB ourselves, dropping the photos looked at longest ago.
class PhotoDiskCache {
  PhotoDiskCache._();

  static final instance = PhotoDiskCache._();
  static const _trimAbove = 120 * 1024 * 1024;
  static const _trimTo = 80 * 1024 * 1024;

  final http.Client _client = http.Client();
  Future<Directory?>? _dir;

  Future<Directory?> _folder() => _dir ??= () async {
    try {
      final dir = Directory('${(await getApplicationCacheDirectory()).path}/photos');
      await dir.create(recursive: true);
      unawaited(_trim(dir));
      return dir;
    } catch (_) {
      // No cache folder (tests, an unusual platform): photos still load, they are just not kept.
      return null;
    }
  }();

  Future<Uint8List> bytes(String url, {String? key}) async {
    final dir = await _folder();
    final file = dir == null ? null : File('${dir.path}/${fileName(key ?? url)}');
    if (file != null && file.existsSync()) {
      try {
        final bytes = await file.readAsBytes();
        // Remember it was used, so trimming removes old photos first.
        unawaited(file.setLastModified(DateTime.now()).catchError((Object _) {}));
        return bytes;
      } catch (_) {
        // A broken copy: download it again below.
      }
    }
    final res = await _client.get(Uri.parse(url)).timeout(const Duration(seconds: 30));
    if (res.statusCode != 200 || res.bodyBytes.isEmpty) throw HttpException('Photo answered ${res.statusCode}', uri: Uri.parse(url));
    if (file != null) {
      try {
        // A temporary name first: a half-written file is never taken for a photo.
        final part = File('${file.path}.part');
        await part.writeAsBytes(res.bodyBytes, flush: true);
        await part.rename(file.path);
      } catch (_) {
        // Full disk: show the photo anyway, just don't keep it.
      }
    }
    return res.bodyBytes;
  }

  /// A short steady file name for an address (two 32-bit FNV-1a hashes).
  @visibleForTesting
  static String fileName(String url) {
    var a = 0x811c9dc5;
    var b = 0x050c5d1f;
    for (final unit in url.codeUnits) {
      a = ((a ^ unit) * 0x01000193) & 0xffffffff;
      b = ((b ^ unit) * 0x01000193 + 0x9e3779b9) & 0xffffffff;
    }
    return '${a.toRadixString(16).padLeft(8, '0')}${b.toRadixString(16).padLeft(8, '0')}.img';
  }

  Future<void> _trim(Directory dir) async {
    try {
      final files = <(File, FileStat)>[];
      var total = 0;
      await for (final entry in dir.list()) {
        if (entry is! File) continue;
        final stat = await entry.stat();
        files.add((entry, stat));
        total += stat.size;
      }
      if (total <= _trimAbove) return;
      files.sort((x, y) => x.$2.modified.compareTo(y.$2.modified));
      for (final (file, stat) in files) {
        if (total <= _trimTo) break;
        total -= stat.size;
        await file.delete();
      }
    } catch (_) {
      // Trimming is housekeeping; it never breaks the app.
    }
  }
}
