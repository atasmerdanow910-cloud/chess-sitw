import 'dart:convert';

import 'package:bazar_tm/core/api/api_client.dart';
import 'package:bazar_tm/core/auth/session_storage.dart';
import 'package:bazar_tm/data/auth_store.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'helpers.dart';

/// A small stand-in for the Bazar TM API: sign-in, the seller panel and the owner's invites.
/// It answers with the same JSON and error codes as the real server (see server/test).
class FakeServer {
  /// Seller's shop profile and products, by the seller's phone.
  final Map<String, Map<String, dynamic>> shops = {};
  final Map<String, List<Map<String, dynamic>>> products = {};
  final List<Map<String, dynamic>> invites = [];
  int uploads = 0;

  static const categories = [
    {'id': 'clothes', 'parentId': null, 'nameRu': 'Одежда', 'nameTk': 'Eşikler', 'icon': 'checkroom'},
    {'id': 'phones', 'parentId': null, 'nameRu': 'Телефоны', 'nameTk': 'Telefonlar', 'icon': 'smartphone'},
    {'id': 'home', 'parentId': null, 'nameRu': 'Для дома', 'nameTk': 'Öý üçin', 'icon': 'chair'},
  ];

  /// Adds a product to a seller's shop, with [photos] photos.
  Map<String, dynamic> addProduct(
    String sellerPhone,
    String title, {
    double price = 100,
    int stock = 5,
    int photos = 0,
    bool visible = true,
  }) {
    _counter++;
    final product = <String, dynamic>{
      'id': 'p-$_counter',
      'title': title,
      'description': '',
      'categoryId': 'phones',
      'price': price,
      'stock': stock,
      'visible': visible,
      'colors': <String>[],
      'sizes': <String>[],
      'photos': [for (var i = 0; i < photos; i++) _photo()],
      'views': 0,
    };
    products.putIfAbsent(sellerPhone, () => []).insert(0, product);
    return product;
  }

  Map<String, dynamic> _photo() {
    _counter++;
    return {
      'id': 'ph-$_counter',
      'url': '/bazar-media/products/s/$_counter.webp',
      'thumbUrl': '/bazar-media/products/s/${_counter}_t.webp',
      'width': 1280,
      'height': 960,
    };
  }

  void _openShop(String phone, String name) {
    shops[phone] = {
      'id': 's-${shops.length + 1}',
      'name': name,
      'status': 'active',
      'subscriptionUntil': DateTime.now().add(const Duration(days: 30)).toUtc().toIso8601String(),
      'description': '',
      'address': '',
      'phone': '',
      'hours': '',
      'legalName': '',
      'returnPolicy': '',
      'logoUrl': null,
      'productCount': 0,
    };
  }

  final Map<String, Map<String, dynamic>> _users = {}; // phone → user json
  final Map<String, String> _passwords = {}; // phone → password
  final Map<String, String> _refresh = {}; // refresh token → phone
  final Map<String, String> _access = {}; // access token → phone
  int _counter = 0;

  bool offline = false;
  int refreshCalls = 0;
  int logoutCalls = 0;
  String? validInvite;
  final List<String> paths = [];

  static const baseUrl = 'https://api.test/api/v1';

  late final http.Client client = MockClient(_handle);

  AuthStore auth({SessionStorage? storage}) => AuthStore(
    api: ApiClient(baseUrl: baseUrl, httpClient: client),
    storage: storage ?? MemorySessionStorage(),
    google: NoGoogle(),
  );

  void addUser(String phone, String password, {String name = 'Aýna', String role = 'buyer', bool mustChangePassword = false}) {
    _users[phone] = {
      'id': 'u${_users.length + 1}',
      'role': role,
      'name': name,
      'phone': phone,
      'email': null,
      'locale': 'ru',
      'hasPassword': true,
      'googleLinked': false,
      'mustChangePassword': mustChangePassword,
      'shop': role == 'seller'
          ? {
              'id': 's-1',
              'name': 'Ak Ýol Trade — elektronika we telefonlar',
              'status': 'active',
              'subscriptionUntil': '2030-01-31T00:00:00.000Z',
            }
          : null,
    };
    _passwords[phone] = password;
    if (role == 'seller') _openShop(phone, 'Ak Ýol Trade — elektronika we telefonlar');
  }

  /// Makes every issued access token expire, as after 15 minutes.
  void expireAccessTokens() => _access.clear();

  Map<String, dynamic> _tokens(String phone) {
    _counter++;
    final access = 'acc-$_counter';
    final refresh = 'ref-$_counter';
    _access[access] = phone;
    _refresh[refresh] = phone;
    return {'accessToken': access, 'accessExpiresIn': 900, 'refreshToken': refresh, 'refreshExpiresAt': '2030-01-01T00:00:00.000Z'};
  }

  http.Response _json(int status, Map<String, dynamic> body) =>
      http.Response.bytes(utf8.encode(jsonEncode(body)), status, headers: {'content-type': 'application/json; charset=utf-8'});

  http.Response _error(int status, String code) => _json(status, {'statusCode': status, 'error': code, 'message': code});

  Future<http.Response> _handle(http.Request r) async {
    if (offline) throw http.ClientException('offline');
    final path = r.url.path.replaceFirst('/api/v1', '');
    paths.add('${r.method} $path');
    final multipart = r.headers['content-type']?.startsWith('multipart/') ?? false;
    final body = multipart || r.bodyBytes.isEmpty ? <String, dynamic>{} : jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
    final bearer = r.headers['Authorization']?.replaceFirst('Bearer ', '');
    final me = bearer == null ? null : _access[bearer];

    switch ((r.method, path)) {
      case ('POST', '/auth/register'):
        final phone = (body['phone'] as String).replaceAll(' ', '');
        if (_users.containsKey(phone)) return _error(409, 'phone_taken');
        if ((body['password'] as String).length < 8) return _error(400, 'weak_password');
        addUser(phone, body['password'] as String, name: body['name'] as String);
        return _json(201, {'user': _users[phone], 'tokens': _tokens(phone)});
      case ('POST', '/auth/login'):
        final phone = (body['phone'] as String).replaceAll(' ', '');
        if (_passwords[phone] != body['password']) return _error(401, 'invalid_credentials');
        return _json(200, {'user': _users[phone], 'tokens': _tokens(phone)});
      case ('POST', '/auth/refresh'):
        refreshCalls++;
        final phone = _refresh.remove(body['refreshToken']);
        if (phone == null) return _error(401, 'invalid_refresh');
        return _json(200, {'tokens': _tokens(phone)});
      case ('POST', '/auth/logout'):
        logoutCalls++;
        _refresh.remove(body['refreshToken']);
        return http.Response('', 204);
      case ('POST', '/auth/logout-all'):
        if (me == null) return _error(401, 'session_expired');
        _refresh.removeWhere((_, p) => p == me);
        _access.removeWhere((_, p) => p == me);
        return http.Response('', 204);
      case ('GET', '/me'):
        if (me == null) return _error(401, 'session_expired');
        return _json(200, _users[me]!);
      case ('PATCH', '/me'):
        if (me == null) return _error(401, 'session_expired');
        _users[me]!.addAll(body);
        return _json(200, _users[me]!);
      case ('POST', '/me/password'):
        if (me == null) return _error(401, 'session_expired');
        if (_users[me]!['hasPassword'] == true && body['currentPassword'] != _passwords[me]) return _error(400, 'wrong_password');
        _passwords[me] = body['newPassword'] as String;
        _users[me]!['mustChangePassword'] = false;
        return http.Response('', 204);
      case ('POST', '/invites/redeem'):
        if (me == null) return _error(401, 'session_expired');
        final code = (body['code'] as String).toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
        if (code != validInvite) return _error(400, 'invite_invalid');
        _openShop(me, 'Täze Dükan');
        _users[me]!
          ..['role'] = 'seller'
          ..['shop'] = {
            'id': 's-new',
            'name': 'Täze Dükan',
            'status': 'active',
            'subscriptionUntil': DateTime.now().add(const Duration(days: 30)).toUtc().toIso8601String(),
          };
        return _json(200, _users[me]!);
    }
    if (path == '/categories' && r.method == 'GET') return _json(200, {'items': categories});
    if (path.startsWith('/seller/')) return _seller(r.method, path, body, me, multipart);
    if (path.startsWith('/admin/')) return _admin(r.method, path, body, me);
    return _error(404, 'not_found');
  }

  http.Response _seller(String method, String path, Map<String, dynamic> body, String? me, bool multipart) {
    if (me == null) return _error(401, 'session_expired');
    if (_users[me]!['role'] != 'seller' || shops[me] == null) return _error(403, 'forbidden');
    final shop = shops[me]!;
    final list = products.putIfAbsent(me, () => []);
    shop['productCount'] = list.length;
    final parts = path.split('/'); // ['', 'seller', 'products', id, 'photos', photoId]
    Map<String, dynamic>? find(String id) => list.where((p) => p['id'] == id).firstOrNull;

    if (path == '/seller/shop') {
      if (method == 'PATCH') shop.addAll(body);
      return _json(200, shop);
    }
    if (path == '/seller/shop/logo' && method == 'POST') {
      uploads++;
      shop['logoUrl'] = '/bazar-media/logos/${++_counter}.webp';
      return _json(200, shop);
    }
    if (path == '/seller/products') {
      if (method == 'GET') return _json(200, {'items': list, 'total': list.length});
      if ((body['price'] as num) <= 0) return _error(400, 'validation_failed');
      final product = addProduct(me, body['title'] as String, price: (body['price'] as num).toDouble(), stock: body['stock'] as int);
      product.addAll({...body, 'visible': true});
      return _json(201, product);
    }
    final product = parts.length > 3 ? find(parts[3]) : null;
    if (product == null) return _error(404, 'not_found');
    final photos = (product['photos'] as List).cast<Map<String, dynamic>>();
    if (parts.length == 4) {
      if (method == 'GET') return _json(200, product);
      if (method == 'PATCH') {
        product.addAll(body);
        return _json(200, product);
      }
      if (method == 'DELETE') {
        list.remove(product);
        return http.Response('', 204);
      }
    }
    if (parts.length == 5 && parts[4] == 'photos' && method == 'POST' && multipart) {
      if (photos.length >= 10) return _error(400, 'too_many_photos');
      uploads++;
      photos.add(_photo());
      return _json(201, product);
    }
    if (parts.length == 6 && parts[5] == 'order' && method == 'PUT') {
      final ids = (body['ids'] as List).cast<String>();
      product['photos'] = [for (final id in ids) photos.firstWhere((p) => p['id'] == id)];
      return _json(200, product);
    }
    if (parts.length == 6 && method == 'DELETE') {
      photos.removeWhere((p) => p['id'] == parts[5]);
      return _json(200, product);
    }
    return _error(404, 'not_found');
  }

  http.Response _admin(String method, String path, Map<String, dynamic> body, String? me) {
    if (me == null) return _error(401, 'session_expired');
    if (_users[me]!['role'] != 'owner') return _error(403, 'forbidden');
    if (path == '/admin/invites' && method == 'GET') return _json(200, {'items': invites});
    if (path == '/admin/invites' && method == 'POST') {
      _counter++;
      final invite = {
        'id': 'inv-$_counter',
        'sellerName': body['sellerName'],
        'sellerPhone': body['sellerPhone'],
        'shopId': 'shop-$_counter',
        'shopName': body['shopName'],
        'status': 'active',
        'expiresAt': DateTime.now().add(const Duration(days: 7)).toUtc().toIso8601String(),
        'usedAt': null,
        'createdAt': DateTime.now().toUtc().toIso8601String(),
      };
      invites.insert(0, invite);
      final suffix = (_counter % 100).toString().padLeft(2, '0');
      validInvite = 'ABCDEFGH$suffix';
      return _json(201, {'code': 'ABCD-EFGH-$suffix', 'invite': invite});
    }
    final match = RegExp(r'^/admin/invites/([^/]+)/revoke$').firstMatch(path);
    if (match != null && method == 'POST') {
      final invite = invites.where((i) => i['id'] == match[1]).firstOrNull;
      if (invite == null || invite['status'] != 'active') return _error(404, 'not_found');
      invite['status'] = 'revoked';
      return http.Response('', 204);
    }
    return _error(404, 'not_found');
  }
}
