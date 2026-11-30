import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart' show MediaType;

/// Error from the server or the network. [code] matches the server's error codes
/// (invalid_credentials, phone_taken, …) plus `network` and `not_configured` from the app itself.
class ApiException implements Exception {
  const ApiException(this.code, {this.status, this.retryAfterSeconds, this.details = const {}});

  final String code;
  final int? status;
  final int? retryAfterSeconds;

  /// The rest of the server's answer, e.g. which products are sold out and how many are left.
  final Map<String, dynamic> details;

  bool get isNetwork => code == 'network';

  @override
  String toString() => 'ApiException($code, $status)';
}

/// One file of a multipart upload.
typedef UploadFile = ({String field, List<int> bytes, String filename, String contentType});

/// Sends a multipart request in 64 KB pieces and reports how much of it went out.
class _ProgressRequest extends http.BaseRequest {
  _ProgressRequest(this._inner, this._onProgress) : super(_inner.method, _inner.url) {
    headers.addAll(_inner.headers);
  }

  final http.MultipartRequest _inner;
  final void Function(double sent) _onProgress;

  @override
  http.ByteStream finalize() {
    final body = _inner.finalize();
    headers.addAll(_inner.headers);
    contentLength = _inner.contentLength;
    super.finalize();
    final total = _inner.contentLength;
    var sent = 0;
    return http.ByteStream(
      body.transform(
        StreamTransformer.fromHandlers(
          handleData: (List<int> chunk, EventSink<List<int>> sink) {
            for (var i = 0; i < chunk.length; i += 65536) {
              final piece = chunk.sublist(i, i + 65536 > chunk.length ? chunk.length : i + 65536);
              sink.add(piece);
              sent += piece.length;
              if (total > 0) _onProgress(sent / total);
            }
          },
        ),
      ),
    );
  }
}

/// Thin JSON client for the Bazar TM API.
/// Slow mobile internet: one timeout for every request, no silent retries of POSTs.
/// An expired access token is refreshed once through [onUnauthorized] and the request is repeated.
class ApiClient {
  ApiClient({required String baseUrl, http.Client? httpClient, this.timeout = const Duration(seconds: 20)})
    : baseUrl = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl,
      _http = httpClient ?? http.Client();

  /// For example https://api.example.com/api/v1. Empty in the demo build: there is no server yet.
  final String baseUrl;
  final Duration timeout;
  final http.Client _http;

  String? accessToken;

  /// Called when the server says the access token expired. Returns a new token, or null if signed out.
  Future<String?> Function()? onUnauthorized;

  bool get configured => baseUrl.isNotEmpty;

  Future<Map<String, dynamic>> get(String path) => _send('GET', path);

  Future<Map<String, dynamic>> post(String path, [Object? body, bool auth = true]) => _send('POST', path, body: body, auth: auth);

  Future<Map<String, dynamic>> patch(String path, Object body) => _send('PATCH', path, body: body);

  Future<Map<String, dynamic>> put(String path, Object body) => _send('PUT', path, body: body);

  /// POST with extra headers, e.g. the Idempotency-Key of an order.
  Future<Map<String, dynamic>> postWith(String path, Object body, {Map<String, String> headers = const {}}) =>
      _send('POST', path, body: body, headers: headers);

  Future<Map<String, dynamic>> delete(String path) => _send('DELETE', path);

  /// Sends one file as multipart/form-data in the field "file" (photos).
  Future<Map<String, dynamic>> upload(String path, List<int> bytes, {required String filename, String contentType = 'image/jpeg'}) => _send(
    'POST',
    path,
    multipart: (fields: const {}, files: [(field: 'file', bytes: bytes, filename: filename, contentType: contentType)], onProgress: null),
  );

  /// Multipart upload with several files and text fields (chat files), reporting progress 0…1.
  /// The waiting time grows with the size: a slow mobile network sends ~100 KB a second.
  Future<Map<String, dynamic>> uploadParts(
    String path, {
    Map<String, String> fields = const {},
    required List<UploadFile> files,
    void Function(double sent)? onProgress,
  }) => _send('POST', path, multipart: (fields: fields, files: files, onProgress: onProgress));

  /// A link from the server (/api/v1/…?e=…&s=…) as a full address on the API host.
  String resolve(String link) => Uri.parse(baseUrl).resolve(link).toString();

  /// The real-time channel: wss://host/api/v1/ws (ws:// for a plain http server in development).
  Uri get socketUri {
    final api = Uri.parse(baseUrl);
    return api.replace(scheme: api.scheme == 'https' ? 'wss' : 'ws', path: '${api.path}/ws');
  }

  /// Photos come as paths like /bazar-media/…; they live on the same host as the API.
  String mediaUrl(String path) {
    if (path.startsWith('http://') || path.startsWith('https://')) return path;
    final api = Uri.parse(baseUrl);
    return api.replace(path: path, query: null).toString();
  }

  Future<Map<String, dynamic>> _send(
    String method,
    String path, {
    Object? body,
    ({Map<String, String> fields, List<UploadFile> files, void Function(double sent)? onProgress})? multipart,
    Map<String, String> headers = const {},
    bool auth = true,
    bool retried = false,
  }) async {
    if (!configured) throw const ApiException('not_configured');
    final uri = Uri.parse('$baseUrl$path');
    // A request can be sent only once, so it is built again for the repeat after a token refresh.
    final http.BaseRequest request;
    var size = 0;
    if (multipart != null) {
      final form = http.MultipartRequest(method, uri)..fields.addAll(multipart.fields);
      for (final f in multipart.files) {
        final type = f.contentType.split('/');
        form.files.add(http.MultipartFile.fromBytes(f.field, f.bytes, filename: f.filename, contentType: MediaType(type.first, type.last)));
        size += f.bytes.length;
      }
      request = multipart.onProgress == null ? form : _ProgressRequest(form, multipart.onProgress!);
    } else {
      final plain = http.Request(method, uri);
      if (body != null) {
        plain.headers['Content-Type'] = 'application/json; charset=utf-8';
        plain.body = jsonEncode(body);
      }
      request = plain;
    }
    request.headers.addAll(headers);
    request.headers['Accept'] = 'application/json';
    final token = accessToken;
    if (auth && token != null) request.headers['Authorization'] = 'Bearer $token';

    http.Response response;
    try {
      // Files get more time: about ten seconds per megabyte on a slow mobile network.
      final limit = multipart != null ? timeout * 3 + Duration(seconds: size ~/ 100000) : timeout;
      response = await http.Response.fromStream(await _http.send(request).timeout(limit)).timeout(limit);
    } on TimeoutException {
      throw const ApiException('network');
    } on http.ClientException {
      throw const ApiException('network');
    }

    final json = _decode(response);
    if (response.statusCode >= 200 && response.statusCode < 300) return json;

    final code = json['error'] is String
        ? json['error'] as String
        : switch (response.statusCode) {
            // nginx answers these itself, with an HTML page
            413 => 'file_too_large',
            >= 500 => 'server_unavailable',
            _ => 'unknown',
          };
    final retryable = code == 'session_expired' || code == 'unauthorized';
    if (response.statusCode == 401 && auth && retryable && !retried && onUnauthorized != null) {
      final fresh = await onUnauthorized!();
      if (fresh != null) return _send(method, path, body: body, multipart: multipart, headers: headers, auth: auth, retried: true);
      throw const ApiException('session_expired', status: 401);
    }
    throw ApiException(code, status: response.statusCode, retryAfterSeconds: (json['retryAfterSeconds'] as num?)?.toInt(), details: json);
  }

  Map<String, dynamic> _decode(http.Response response) {
    if (response.bodyBytes.isEmpty) return const {};
    try {
      final value = jsonDecode(utf8.decode(response.bodyBytes));
      return value is Map<String, dynamic> ? value : {'data': value};
    } on FormatException {
      // A proxy or captive portal answered with HTML instead of the API.
      if (response.statusCode >= 200 && response.statusCode < 300) throw const ApiException('unknown');
      return const {};
    }
  }

  void close() => _http.close();
}
