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
  Future<Map<String, dynamic>> upload(String path, List<int> bytes, {required String filename, String contentType = 'image/jpeg'}) =>
      _send('POST', path, file: (bytes: bytes, filename: filename, contentType: contentType));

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
    ({List<int> bytes, String filename, String contentType})? file,
    Map<String, String> headers = const {},
    bool auth = true,
    bool retried = false,
  }) async {
    if (!configured) throw const ApiException('not_configured');
    final uri = Uri.parse('$baseUrl$path');
    // A request can be sent only once, so it is built again for the repeat after a token refresh.
    final http.BaseRequest request;
    if (file != null) {
      final parts = file.contentType.split('/');
      request = http.MultipartRequest(method, uri)
        ..files.add(
          http.MultipartFile.fromBytes('file', file.bytes, filename: file.filename, contentType: MediaType(parts.first, parts.last)),
        );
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
      // Photos get more time: a phone on a slow network uploads ~1 MB.
      final limit = file != null ? timeout * 3 : timeout;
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
      if (fresh != null) return _send(method, path, body: body, file: file, headers: headers, auth: auth, retried: true);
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
