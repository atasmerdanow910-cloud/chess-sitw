import '../platform/device_files.dart';

/// A browser has no app folder: files of waiting messages live in memory.
class PlatformFiles extends MemoryFiles {}
