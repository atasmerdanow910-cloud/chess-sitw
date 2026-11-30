import 'dart:convert';

import 'package:bazar_tm/core/api/api_client.dart';
import 'package:bazar_tm/core/auth/session_storage.dart';
import 'package:bazar_tm/data/auth_store.dart';
import 'package:bazar_tm/data/catalog.dart' show foldForSearch;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'helpers.dart';

/// A small stand-in for the Bazar TM API: sign-in, the seller panel, the owner's invites,
/// the buyer's catalog and favorites.
/// It answers with the same JSON and error codes as the real server (see server/test).
class FakeServer {
  /// Seller's shop profile and products, by the seller's phone.
  final Map<String, Map<String, dynamic>> shops = {};
  final Map<String, List<Map<String, dynamic>>> products = {};
  final List<Map<String, dynamic>> invites = [];
  int uploads = 0;

  /// Saved product ids, by the user's phone.
  final Map<String, Set<String>> favorites = {};

  /// Every request with its query string, e.g. "GET /catalog/products?search=…&sort=cheap".
  final List<String> queries = [];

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
    String categoryId = 'phones',
    int views = 0,
    String description = '',
  }) {
    _counter++;
    final product = <String, dynamic>{
      'id': 'p-$_counter',
      'title': title,
      'description': description,
      'categoryId': categoryId,
      'price': price,
      'stock': stock,
      'visible': visible,
      'colors': <String>[],
      'sizes': <String>[],
      'photos': [for (var i = 0; i < photos; i++) _photo()],
      'views': views,
      // Later products are newer, as on the server.
      'createdAt': DateTime.utc(2026, 11, 1).add(Duration(minutes: _counter)).toIso8601String(),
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
    queries.add('${r.method} $path${r.url.hasQuery ? '?${r.url.query}' : ''}');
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
    if (path.startsWith('/catalog/')) return _catalog(r.method, path, r.url.queryParameters, me);
    if (path == '/favorites' || path.startsWith('/favorites/')) return _favorites(r.method, path, me);
    return _error(404, 'not_found');
  }

  /// Products buyers may see: visible ones of active shops, with their shop.
  Iterable<(Map<String, dynamic>, Map<String, dynamic>)> get _visible sync* {
    for (final entry in products.entries) {
      final shop = shops[entry.key];
      if (shop == null || shop['status'] != 'active') continue;
      for (final p in entry.value) {
        if (p['visible'] == true) yield (p, shop);
      }
    }
  }

  Map<String, dynamic> _card(Map<String, dynamic> p, Map<String, dynamic> shop) => {
    'id': p['id'],
    'title': p['title'],
    'categoryId': p['categoryId'],
    'price': p['price'],
    'stock': p['stock'],
    'views': p['views'],
    'createdAt': p['createdAt'],
    'photo': (p['photos'] as List).isEmpty ? null : (p['photos'] as List).first,
    'shop': {'id': shop['id'], 'name': shop['name'], 'logoUrl': shop['logoUrl']},
  };

  Map<String, dynamic> _shopCard(Map<String, dynamic> shop) => {
    'id': shop['id'],
    'name': shop['name'],
    'logoUrl': shop['logoUrl'],
    'address': shop['address'],
    'productCount': _visible.where((v) => v.$2 == shop).length,
  };

  http.Response _catalog(String method, String path, Map<String, String> q, String? me) {
    if (method != 'GET') return _error(404, 'not_found');
    final parts = path.split('/'); // ['', 'catalog', 'products', id, 'contact']
    if (path == '/catalog/home') {
      final items = _visible.toList()..sort((a, b) => (b.$1['createdAt'] as String).compareTo(a.$1['createdAt'] as String));
      return _json(200, {
        'categories': categories,
        'newProducts': [for (final (p, s) in items.take(12)) _card(p, s)],
        'popularShops': [
          for (final s in shops.values)
            if (s['status'] == 'active' && _visible.any((v) => v.$2 == s)) _shopCard(s),
        ],
      });
    }
    if (path == '/catalog/products') {
      final text = foldForSearch(q['search'] ?? '');
      final min = num.tryParse(q['priceMin'] ?? '');
      final max = num.tryParse(q['priceMax'] ?? '');
      final list = _visible.where((v) {
        final p = v.$1;
        if (q['categoryId'] != null && p['categoryId'] != q['categoryId']) return false;
        if (q['shopId'] != null && v.$2['id'] != q['shopId']) return false;
        if (min != null && (p['price'] as num) < min) return false;
        if (max != null && (p['price'] as num) > max) return false;
        return text.isEmpty || foldForSearch(p['title'] as String).contains(text);
      }).toList();
      int by(Map<String, dynamic> a, Map<String, dynamic> b) => switch (q['sort'] ?? 'popular') {
        'cheap' => (a['price'] as num).compareTo(b['price'] as num),
        'expensive' => (b['price'] as num).compareTo(a['price'] as num),
        'new' => (b['createdAt'] as String).compareTo(a['createdAt'] as String),
        _ => (b['views'] as int).compareTo(a['views'] as int),
      };
      // In-stock goods always come first, as on the server.
      list.sort((a, b) {
        final stock = ((a.$1['stock'] as int) == 0 ? 1 : 0).compareTo((b.$1['stock'] as int) == 0 ? 1 : 0);
        return stock != 0 ? stock : by(a.$1, b.$1);
      });
      return _json(200, _page([for (final (p, s) in list) _card(p, s)], q));
    }
    if (parts.length == 4 && parts[2] == 'products') {
      final found = _visible.where((v) => v.$1['id'] == parts[3]).firstOrNull;
      if (found == null) return _error(404, 'not_found');
      final (p, shop) = found;
      final detail = {
        ..._card(p, shop),
        'description': p['description'],
        'colors': p['colors'],
        'sizes': p['sizes'],
        'photos': p['photos'],
        'shop': {'id': shop['id'], 'name': shop['name'], 'logoUrl': shop['logoUrl'], 'address': shop['address'], 'hours': shop['hours']},
      }..remove('photo');
      return _json(200, detail);
    }
    if (path == '/catalog/shops') {
      final text = foldForSearch(q['search'] ?? '');
      final list = [
        for (final s in shops.values)
          if (s['status'] == 'active' && (text.isEmpty || foldForSearch(s['name'] as String).contains(text))) _shopCard(s),
      ];
      return _json(200, _page(list, q));
    }
    final shop = parts.length >= 4 && parts[2] == 'shops'
        ? shops.values.where((s) => s['id'] == parts[3] && s['status'] == 'active').firstOrNull
        : null;
    if (shop == null) return _error(404, 'not_found');
    if (parts.length == 4) {
      return _json(200, {
        ..._shopCard(shop),
        'description': shop['description'],
        'hours': shop['hours'],
        'legalName': shop['legalName'],
        'returnPolicy': shop['returnPolicy'],
        'hasPhone': (shop['phone'] as String? ?? '').isNotEmpty,
        'createdAt': '2026-11-01T00:00:00.000Z',
      });
    }
    if (parts.length == 5 && parts[4] == 'contact') {
      // Only signed-in users get the phone (decision of Day 4).
      if (me == null) return _error(401, 'unauthorized');
      final phone = shop['phone'] as String? ?? '';
      return _json(200, {'phone': phone.isEmpty ? null : phone});
    }
    return _error(404, 'not_found');
  }

  Map<String, dynamic> _page(List<Map<String, dynamic>> all, Map<String, String> q) {
    final offset = int.tryParse(q['offset'] ?? '') ?? 0;
    final limit = int.tryParse(q['limit'] ?? '') ?? 20;
    final end = offset + limit > all.length ? all.length : offset + limit;
    return {
      'items': offset >= all.length ? <Map<String, dynamic>>[] : all.sublist(offset, end),
      'hasMore': end < all.length,
      if (offset == 0) 'total': all.length,
    };
  }

  http.Response _favorites(String method, String path, String? me) {
    if (me == null) return _error(401, 'unauthorized');
    final mine = favorites.putIfAbsent(me, () => <String>{});
    final visible = {for (final (p, s) in _visible) p['id'] as String: (p, s)};
    if (path == '/favorites' && method == 'GET') {
      return _json(200, {
        'items': [
          for (final id in mine.toList().reversed)
            if (visible[id] != null) _card(visible[id]!.$1, visible[id]!.$2),
        ],
      });
    }
    if (path == '/favorites/ids' && method == 'GET') return _json(200, {'ids': mine.where(visible.containsKey).toList()});
    final id = path.split('/').last;
    if (method == 'PUT') {
      if (!visible.containsKey(id)) return _error(404, 'not_found');
      mine.add(id);
      return http.Response('', 204);
    }
    if (method == 'DELETE') {
      mine.remove(id);
      return http.Response('', 204);
    }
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
