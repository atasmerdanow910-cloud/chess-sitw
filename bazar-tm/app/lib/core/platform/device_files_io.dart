import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import '../util/uuid.dart';
import 'device_files.dart';

/// Files of waiting messages in the app's own folder (not visible to other apps).
class PlatformFiles implements DeviceFiles {
  Future<Directory>? _dir;

  Future<Directory> _folder() => _dir ??= () async {
    final dir = Directory('${(await getApplicationSupportDirectory()).path}/outbox');
    await dir.create(recursive: true);
    return dir;
  }();

  @override
  Future<String> keep(List<int> bytes, String extension) async {
    final file = File('${(await _folder()).path}/${uuidV4()}.$extension');
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  @override
  Future<String> adopt(String sourcePath, String extension) async {
    final target = '${(await _folder()).path}/${uuidV4()}.$extension';
    await File(sourcePath).copy(target);
    return target;
  }

  @override
  Future<Uint8List?> read(String path) async {
    final file = File(path);
    return file.existsSync() ? file.readAsBytes() : null;
  }

  @override
  Future<void> remove(String path) async {
    try {
      await File(path).delete();
    } on FileSystemException {
      // Already gone.
    }
  }

  @override
  Future<String> scratch(String extension) async => '${(await getTemporaryDirectory()).path}/${uuidV4()}.$extension';
}
