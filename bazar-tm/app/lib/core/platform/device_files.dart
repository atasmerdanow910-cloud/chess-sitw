/// Files of messages waiting to be sent (photos, videos, voice): they must survive an app
/// restart on a phone, so a message typed in a lift is sent when the network comes back.
library;

import 'dart:typed_data';

import 'device_files_web.dart' if (dart.library.io) 'device_files_io.dart' as platform;

abstract class DeviceFiles {
  /// The phone's storage (a browser keeps files in memory only).
  factory DeviceFiles() = platform.PlatformFiles;

  /// Saves [bytes] and returns where they are.
  Future<String> keep(List<int> bytes, String extension);

  /// Copies a file (a recording, a compressed video) into the kept folder.
  Future<String> adopt(String sourcePath, String extension);

  Future<Uint8List?> read(String path);

  Future<void> remove(String path);

  /// A path for a new recording.
  Future<String> scratch(String extension);
}

/// Files in memory: the browser build and tests.
class MemoryFiles implements DeviceFiles {
  final _files = <String, Uint8List>{};
  var _next = 0;

  @override
  Future<String> keep(List<int> bytes, String extension) async {
    final path = 'memory://${_next++}.$extension';
    _files[path] = Uint8List.fromList(bytes);
    return path;
  }

  @override
  Future<String> adopt(String sourcePath, String extension) async {
    final bytes = _files[sourcePath];
    if (bytes == null) throw StateError('No such file: $sourcePath');
    return keep(bytes, extension);
  }

  @override
  Future<Uint8List?> read(String path) async => _files[path];

  @override
  Future<void> remove(String path) async => _files.remove(path);

  @override
  Future<String> scratch(String extension) async => 'memory://${_next++}.$extension';
}
