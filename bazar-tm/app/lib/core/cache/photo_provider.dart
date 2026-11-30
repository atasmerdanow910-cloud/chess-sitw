/// Product and shop photos that stay on the phone after the first download (slow, costly
/// internet: a photo is paid for once). In a browser the HTTP cache does this job.
library;

export 'photo_provider_web.dart' if (dart.library.io) 'photo_provider_io.dart';
