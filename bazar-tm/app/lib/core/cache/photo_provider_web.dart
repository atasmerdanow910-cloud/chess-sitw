import 'package:flutter/painting.dart';

/// In a browser the HTTP cache keeps photos: the server marks them as never changing.
ImageProvider photoProvider(String url, {String? cacheKey}) => NetworkImage(url);
