import 'dart:async';
import 'dart:convert';

import 'package:bazar_tm/core/api/api_client.dart';
import 'package:bazar_tm/core/auth/session_storage.dart';
import 'package:bazar_tm/data/auth_store.dart';
import 'package:bazar_tm/data/catalog.dart' show foldForSearch;
import 'package:bazar_tm/data/chat_socket.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:web_socket/testing.dart';
import 'package:web_socket/web_socket.dart';
import 'package:web_socket_channel/adapter_web_socket_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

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

  /// Orders, newest first. Each keeps the buyer's and the seller's phone for the access checks.
  final List<Map<String, dynamic>> orders = [];
  int _orderNumber = 1000;

  /// Idempotency-Key of every order request, in order.
  final List<String?> orderKeys = [];

  /// The next order is made, but its answer is lost on the way (a dropped mobile connection).
  bool loseNextOrderAnswer = false;

  /// Conversations by id: buyer and seller phones, messages, read/delivered marks, blocks.
  final Map<String, Map<String, dynamic>> chats = {};
  final List<Map<String, dynamic>> reports = [];
  int chatUploads = 0;

  /// The next chat message is saved, but its answer is lost (the app must not send it twice).
  bool loseNextMessageAnswer = false;

  /// Server side of the apps' WebSocket connections, by phone, and every frame the apps sent.
  final Map<String, List<WebSocket>> sockets = {};
  final List<Map<String, dynamic>> socketFrames = [];

  /// The app's Firebase settings the server gives out (null: push is not set up).
  Map<String, dynamic>? firebase;

  /// Registered phones (PUT /devices/current) by the user's phone number.
  final Map<String, Map<String, dynamic>> devices = {};

  // ---- day 8: reviews, the owner's messages ---------------------------------------------------------

  /// Reviews, newest first: {id, orderId, shopId, buyer (phone), rating, text, reply, repliedAt, hidden, edited, createdAt}.
  final List<Map<String, dynamic>> reviews = [];

  /// The owner's messages, newest first, as GET /admin/broadcasts lists them.
  final List<Map<String, dynamic>> broadcasts = [];

  /// When each user last opened "Сообщения площадки", by phone.
  final Map<String, DateTime> announcementsSeen = {};

  /// A finished order of [product] from [buyer], handed over [daysAgo] days ago.
  Map<String, dynamic> addDeliveredOrder(String buyer, String seller, Map<String, dynamic> product, {int qty = 1, int daysAgo = 1}) {
    final shop = shops[seller]!;
    final at = DateTime.now().subtract(Duration(days: daysAgo)).toUtc();
    final made = at.subtract(const Duration(hours: 5));
    _counter++;
    final order = <String, dynamic>{
      'id': 'o-$_counter',
      'number': ++_orderNumber,
      'status': 'delivered',
      'buyer': buyer,
      'seller': seller,
      'key': null,
      'shop': {'id': shop['id'], 'name': shop['name'], 'logoUrl': shop['logoUrl']},
      'items': [
        {
          'productId': product['id'],
          'title': product['title'],
          'price': product['price'],
          'qty': qty,
          'color': null,
          'size': null,
          'photoUrl': null,
        },
      ],
      'total': (product['price'] as num) * qty,
      'itemCount': qty,
      'customer': {'name': _users[buyer]?['name'] ?? 'Aýna', 'phone': buyer, 'address': 'Aşgabat', 'comment': ''},
      'cancelledBy': null,
      'cancelReason': null,
      'events': [
        {'status': 'new', 'actor': 'buyer', 'note': null, 'at': made.toIso8601String()},
        {'status': 'delivered', 'actor': 'seller', 'note': null, 'at': at.toIso8601String()},
      ],
      'createdAt': made.toIso8601String(),
    };
    orders.insert(0, order);
    return order;
  }

  /// A review of [order], as if its buyer had written it.
  Map<String, dynamic> addReview(Map<String, dynamic> order, int rating, {String text = '', String? reply, bool hidden = false}) {
    _counter++;
    final now = DateTime.now().toUtc().toIso8601String();
    final review = <String, dynamic>{
      'id': 'r-$_counter',
      'orderId': order['id'],
      'shopId': (order['shop'] as Map)['id'],
      'buyer': order['buyer'],
      'rating': rating,
      'text': text,
      'reply': reply,
      'repliedAt': reply == null ? null : now,
      'hidden': hidden,
      'edited': false,
      'createdAt': now,
    };
    reviews.insert(0, review);
    return review;
  }

  /// Average (one decimal) and count of the reviews buyers see, as the server's ratingOf.
  Map<String, dynamic> _rating(Iterable<Map<String, dynamic>> list) {
    final shown = list.where((r) => r['hidden'] != true).toList();
    final sum = shown.fold<int>(0, (s, r) => s + (r['rating'] as int));
    return {'average': shown.isEmpty ? null : (sum / shown.length * 10).round() / 10, 'count': shown.length};
  }

  Iterable<Map<String, dynamic>> _reviewsOfShop(Object? shopId) => reviews.where((r) => r['shopId'] == shopId);

  Iterable<Map<String, dynamic>> _reviewsOfProduct(Object? productId) => reviews.where((r) {
    final order = orders.where((o) => o['id'] == r['orderId']).firstOrNull;
    return order != null && (order['items'] as List).any((i) => (i as Map)['productId'] == productId);
  });

  /// "Aýna Orazowa" → "Aýna O.", as the server shows a buyer.
  static String? _shortName(Object? name) {
    final words = (name as String? ?? '').trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return null;
    return words.length > 1 ? '${words[0]} ${words[1][0].toUpperCase()}.' : words[0];
  }

  Map<String, dynamic> _reviewView(Map<String, dynamic> r) {
    final order = orders.where((o) => o['id'] == r['orderId']).firstOrNull;
    return {
      'id': r['id'],
      'rating': r['rating'],
      'text': r['text'],
      'author': _shortName(_users[r['buyer']]?['name']),
      'products': {for (final i in order?['items'] as List? ?? const []) (i as Map)['title']}.take(3).toList(),
      'reply': r['reply'] == null ? null : {'text': r['reply'], 'at': r['repliedAt']},
      'edited': r['edited'] == true,
      'createdAt': r['createdAt'],
    };
  }

  Map<String, dynamic> _shopReviewView(Map<String, dynamic> r) => {
    ..._reviewView(r),
    'orderId': r['orderId'],
    'orderNumber': orders.where((o) => o['id'] == r['orderId']).firstOrNull?['number'] ?? 0,
    'hidden': r['hidden'] == true,
    'canReply': r['reply'] == null && r['hidden'] != true,
  };

  Map<String, dynamic> _reviewsPage(
    List<Map<String, dynamic>> all,
    Map<String, String> q,
    Map<String, dynamic> Function(Map<String, dynamic>) view,
  ) {
    final offset = int.tryParse(q['offset'] ?? '') ?? 0;
    final limit = int.tryParse(q['limit'] ?? '') ?? 20;
    final end = offset + limit > all.length ? all.length : offset + limit;
    return {
      'items': [
        if (offset < all.length)
          for (final r in all.sublist(offset, end)) view(r),
      ],
      'hasMore': end < all.length,
    };
  }

  /// Who gets the owner's messages for a group, and what a user's own list looks like.
  List<String> _audiencesOf(String phone) => switch (_users[phone]?['role']) {
    'seller' => const ['sellers'],
    'buyer' => const ['buyers'],
    'owner' => const ['sellers', 'buyers'],
    _ => const <String>[],
  };

  List<Map<String, dynamic>> _announcementsFor(String phone) {
    final audiences = _audiencesOf(phone);
    final seen = announcementsSeen[phone];
    return [
      for (final b in broadcasts)
        if (audiences.contains(b['audience']))
          {
            'id': b['id'],
            'title': b['title'],
            'body': b['body'],
            'createdAt': b['createdAt'],
            'isNew': seen == null || DateTime.parse(b['createdAt'] as String).isAfter(seen),
          },
    ];
  }

  int _unreadAnnouncements(String phone) => _announcementsFor(phone).where((a) => a['isNew'] == true).length;

  http.Response _announcements(String method, String path, String? me) {
    if (me == null) return _error(401, 'session_expired');
    final items = _announcementsFor(me);
    final unread = items.where((a) => a['isNew'] == true).length;
    if (path == '/announcements' && method == 'GET') return _json(200, {'items': items, 'unread': unread});
    if (path == '/announcements/unread' && method == 'GET') return _json(200, {'count': unread});
    if (path == '/announcements/seen' && method == 'POST') {
      announcementsSeen[me] = DateTime.now();
      return http.Response('', 204);
    }
    return _error(404, 'not_found');
  }

  /// The seller's figures, worked out like GET /seller/stats.
  Map<String, dynamic> _sellerStats(String phone, Map<String, dynamic> shop) {
    final list = products[phone] ?? const <Map<String, dynamic>>[];
    final mine = orders.where((o) => o['seller'] == phone).toList();
    int count(String status) => mine.where((o) => o['status'] == status).length;
    final delivered = mine.where((o) => o['status'] == 'delivered').fold<num>(0, (s, o) => s + (o['total'] as num));
    final pieces = <String, int>{};
    for (final o in mine.where((o) => o['status'] != 'cancelled')) {
      for (final i in (o['items'] as List).cast<Map<String, dynamic>>()) {
        pieces[i['productId'] as String] = (pieces[i['productId']] ?? 0) + (i['qty'] as int);
      }
    }
    Map<String, dynamic>? productOf(String id) => list.where((p) => p['id'] == id).firstOrNull;
    final viewed = list.where((p) => (p['views'] as int) > 0).toList()..sort((a, b) => (b['views'] as int).compareTo(a['views'] as int));
    final ordered = pieces.entries.where((e) => productOf(e.key) != null).toList()..sort((a, b) => b.value.compareTo(a.value));
    final today = DateTime.now();
    Map<String, dynamic> dayOf(int back) {
      final day = DateTime(today.year, today.month, today.day - back);
      final those = mine.where((o) {
        final at = DateTime.parse(o['createdAt'] as String).toLocal();
        return at.year == day.year && at.month == day.month && at.day == day.day;
      });
      return {
        'day': day.toIso8601String().substring(0, 10),
        'orders': those.length,
        'amount': those.where((o) => o['status'] != 'cancelled').fold<num>(0, (s, o) => s + (o['total'] as num)),
      };
    }

    return {
      'views': list.fold<int>(0, (s, p) => s + (p['views'] as int)),
      'products': {
        'total': list.length,
        'visible': list.where((p) => p['visible'] == true && p['moderation'] == null).length,
        'outOfStock': list.where((p) => p['stock'] == 0).length,
      },
      'orders': {
        for (final status in ['new', 'confirmed', 'shipping', 'delivered', 'cancelled']) status: count(status),
        'total': mine.length,
      },
      'revenue': {'month': delivered, 'total': delivered},
      'ordersByDay': [for (var back = 13; back >= 0; back--) dayOf(back)],
      'topViewed': [
        for (final p in viewed.take(5)) {'id': p['id'], 'title': p['title'], 'photoUrl': null, 'value': p['views']},
      ],
      'topOrdered': [
        for (final e in ordered.take(5)) {'id': e.key, 'title': productOf(e.key)!['title'], 'photoUrl': null, 'value': e.value},
      ],
      'rating': _rating(_reviewsOfShop(shop['id'])),
    };
  }

  // ---- the owner panel (day 7) -------------------------------------------------------------------

  /// Tariffs, as the server seeds them; tests may change prices and limits.
  final List<Map<String, dynamic>> plans = [
    {'id': 'trial', 'nameRu': 'Пробный', 'nameTk': 'Synag', 'price': 0, 'productLimit': 50, 'priority': false, 'isActive': true},
    {'id': 'start', 'nameRu': 'Старт', 'nameTk': 'Başlangyç', 'price': 100, 'productLimit': 50, 'priority': false, 'isActive': true},
    {'id': 'business', 'nameRu': 'Бизнес', 'nameTk': 'Biznes', 'price': 200, 'productLimit': 300, 'priority': false, 'isActive': true},
    {'id': 'pro', 'nameRu': 'Про', 'nameTk': 'Pro', 'price': 350, 'productLimit': null, 'priority': true, 'isActive': true},
  ];
  final Map<String, dynamic> settings = {
    'graceDays': 3,
    'reminderDays': 5,
    'trialDays': 30,
    'founderPrice': 50,
    'founderMonths': 3,
    'founderSlots': 30,
  };

  /// Subscription payments by shop id, newest first.
  final Map<String, List<Map<String, dynamic>>> payments = {};

  /// Complaints as GET /admin/reports/:id answers them (the list leaves out "chat").
  final List<Map<String, dynamic>> ownerReports = [];

  /// The owner's decisions on complaints: {id, action, note}.
  final List<Map<String, dynamic>> resolutions = [];
  final List<Map<String, dynamic>> banners = [];

  /// The IP log per user id (day 10), as `GET /admin/users/:id/ips` returns it; `ipViews` counts the openings.
  final Map<String, List<Map<String, dynamic>>> ipEvents = {};
  int ipViews = 0;
  final List<Map<String, dynamic>> ownerCategories = [
    for (final (i, c) in categories.indexed) {...c, 'sort': (i + 1) * 10, 'isActive': true, 'productCount': 0},
  ];

  /// The overview's figures; a plain default when null.
  Map<String, dynamic>? stats;

  /// Moves the end of a seller's paid period [days] from now (negative: it already ended).
  void paidFor(String sellerPhone, int days) {
    // An hour less, so "3 days" still reads as 3 days left (they are counted up).
    shops[sellerPhone]!['subscriptionUntil'] = DateTime.now().add(Duration(days: days, hours: -1)).toUtc().toIso8601String();
  }

  Map<String, dynamic> planOf(Map<String, dynamic> shop) => plans.firstWhere((p) => p['id'] == (shop['planId'] ?? 'trial'));

  /// Where a shop stands with paying, worked out like the server does.
  Map<String, dynamic> subscriptionOf(Map<String, dynamic> shop) {
    final untilText = shop['subscriptionUntil'] as String?;
    final until = untilText == null ? null : DateTime.parse(untilText);
    final hiddenFrom = until?.add(Duration(days: settings['graceDays'] as int));
    final base = {'paidUntil': untilText, 'hiddenFrom': hiddenFrom?.toUtc().toIso8601String()};
    if (shop['status'] == 'pending') return {'state': 'pending', 'daysLeft': null, ...base};
    if (shop['status'] == 'blocked') return {'state': 'blocked', 'daysLeft': null, ...base};
    if (until == null) return {'state': 'expired', 'daysLeft': null, ...base};
    final now = DateTime.now();
    int days(DateTime to) => (to.difference(now).inMilliseconds / 86400000).ceil().clamp(0, 100000);
    final reminder = settings['reminderDays'] as int;
    if (until.isAfter(now)) return {'state': days(until) <= reminder ? 'ending' : 'paid', 'daysLeft': days(until), ...base};
    if (hiddenFrom!.isAfter(now)) return {'state': 'grace', 'daysLeft': days(hiddenFrom), ...base};
    return {'state': 'expired', 'daysLeft': 0, ...base};
  }

  Map<String, dynamic> _sellerShop(Map<String, dynamic> shop) => {
    ...shop,
    'plan': planOf(shop),
    'subscription': subscriptionOf(shop),
    'rating': _rating(_reviewsOfShop(shop['id'])),
  };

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
      // The shop's link /s/<code> (day 8) and the owner's "verified trader" mark.
      'code': (shops.length + 1).toRadixString(16).padLeft(8, 'a'),
      'verified': false,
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

  AuthStore auth({SessionStorage? storage}) {
    // The app's chat connection goes to this fake server too.
    ChatSocket.debugConnector = connectSocket;
    return AuthStore(
      api: ApiClient(baseUrl: baseUrl, httpClient: client),
      storage: storage ?? MemorySessionStorage(),
      google: NoGoogle(),
    );
  }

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
    if (path == '/orders' || path.startsWith('/orders/')) return _buyerOrders(r, path, body, me);
    if (path.startsWith('/seller/orders')) return _shopOrders(r.method, path, r.url.queryParameters, body, me);
    if (path == '/chats' || path.startsWith('/chats/') || path == '/seller/chats') return _chats(r, path, body, me);
    if (path == '/reports' && r.method == 'POST') {
      if (me == null) return _error(401, 'unauthorized');
      reports.add({...body, 'reporter': me});
      return http.Response('', 204);
    }
    if (path == '/config/push' && r.method == 'GET') return _json(200, {'firebase': firebase});
    if (path == '/devices/poll' && r.method == 'GET') {
      final key = r.headers['Authorization']?.replaceFirst('Device ', '') ?? '';
      final phone = devices.keys.where((p) => key == 'dev-$p.${'k' * 43}').firstOrNull;
      if (phone == null) return _error(401, 'unauthorized');
      final unread = chats.values.where((c) => _inChat(c, phone) && (threadView(c, phone)['unread'] as int) > 0).length;
      final waiting = orders.where((o) => o['seller'] == phone && o['status'] == 'new').length;
      final shop = _users[phone]?['role'] == 'seller' ? shops[phone] : null;
      final sub = shop == null ? null : subscriptionOf(shop);
      final attention = sub != null && ['ending', 'grace', 'expired'].contains(sub['state']);
      return _json(200, {
        'chats': unread,
        'orders': waiting,
        'announcements': _unreadAnnouncements(phone),
        'subscription': attention ? {'state': sub['state'], 'daysLeft': sub['daysLeft'], 'paidUntil': sub['paidUntil']} : null,
      });
    }
    if (path == '/devices/current') {
      if (me == null) return _error(401, 'unauthorized');
      if (r.method == 'DELETE') {
        devices.remove(me);
        return http.Response('', 204);
      }
      devices[me] = body;
      return _json(200, {'id': 'dev-$me', 'pollToken': 'dev-$me.${'k' * 43}'});
    }
    if (path == '/announcements' || path.startsWith('/announcements/')) return _announcements(r.method, path, me);
    if (path.startsWith('/seller/')) return _seller(r.method, path, body, me, multipart, r.url.queryParameters);
    if (path.startsWith('/admin/')) return _admin(r.method, path, body, me, r.url.queryParameters, multipart ? _fields(r) : null);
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
    'shop': {'id': shop['id'], 'name': shop['name'], 'logoUrl': shop['logoUrl'], 'verified': shop['verified'] ?? false},
    'rating': _rating(_reviewsOfProduct(p['id'])),
  };

  Map<String, dynamic> _shopCard(Map<String, dynamic> shop) => {
    'id': shop['id'],
    'name': shop['name'],
    'logoUrl': shop['logoUrl'],
    'address': shop['address'],
    'productCount': _visible.where((v) => v.$2 == shop).length,
    'rating': _rating(_reviewsOfShop(shop['id'])),
    'verified': shop['verified'] ?? false,
  };

  http.Response _catalog(String method, String path, Map<String, String> q, String? me) {
    if (method != 'GET') return _error(404, 'not_found');
    final parts = path.split('/'); // ['', 'catalog', 'products', id, 'contact']
    if (path == '/catalog/home') {
      final items = _visible.toList()..sort((a, b) => (b.$1['createdAt'] as String).compareTo(a.$1['createdAt'] as String));
      return _json(200, {
        'banners': [
          for (final b in banners)
            if (b['isActive'] == true)
              {
                for (final k in ['id', 'imageUrl', 'width', 'height', 'linkType', 'linkId', 'title']) k: b[k],
              },
        ],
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
        'shop': {
          'id': shop['id'],
          'name': shop['name'],
          'logoUrl': shop['logoUrl'],
          'address': shop['address'],
          'hours': shop['hours'],
          'verified': shop['verified'] ?? false,
        },
      }..remove('photo');
      return _json(200, detail);
    }
    if (parts.length == 5 && parts[2] == 'products' && parts[4] == 'reviews') {
      if (!_visible.any((v) => v.$1['id'] == parts[3])) return _error(404, 'not_found');
      final list = _reviewsOfProduct(parts[3]).where((r) => r['hidden'] != true).toList();
      final page = _reviewsPage(list, q, _reviewView);
      return _json(200, (int.tryParse(q['offset'] ?? '') ?? 0) > 0 ? page : {...page, 'summary': _rating(list)});
    }
    if (path == '/catalog/shops') {
      final text = foldForSearch(q['search'] ?? '');
      final list = [
        for (final s in shops.values)
          if (s['status'] == 'active' && (text.isEmpty || foldForSearch(s['name'] as String).contains(text))) _shopCard(s),
      ];
      return _json(200, _page(list, q));
    }
    Map<String, dynamic> detail(Map<String, dynamic> shop) => {
      ..._shopCard(shop),
      'description': shop['description'],
      'hours': shop['hours'],
      'legalName': shop['legalName'],
      'returnPolicy': shop['returnPolicy'],
      'hasPhone': (shop['phone'] as String? ?? '').isNotEmpty,
      'code': shop['code'],
      'createdAt': '2026-11-01T00:00:00.000Z',
    };
    if (parts.length == 5 && parts[2] == 'shops' && parts[3] == 'by-code') {
      final byCode = shops.values.where((s) => s['code'] == parts[4].toLowerCase() && s['status'] == 'active').firstOrNull;
      return byCode == null ? _error(404, 'not_found') : _json(200, detail(byCode));
    }
    final shop = parts.length >= 4 && parts[2] == 'shops'
        ? shops.values.where((s) => s['id'] == parts[3] && s['status'] == 'active').firstOrNull
        : null;
    if (shop == null) return _error(404, 'not_found');
    if (parts.length == 4) return _json(200, detail(shop));
    if (parts.length == 5 && parts[4] == 'reviews') {
      final list = _reviewsOfShop(shop['id']).where((r) => r['hidden'] != true).toList();
      final page = _reviewsPage(list, q, _reviewView);
      if ((int.tryParse(q['offset'] ?? '') ?? 0) > 0) return _json(200, page);
      return _json(200, {
        ...page,
        'summary': {
          ..._rating(list),
          'stars': [for (var star = 1; star <= 5; star++) list.where((r) => r['rating'] == star).length],
        },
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

  Map<String, dynamic> _orderView(Map<String, dynamic> o, {required bool forShop}) {
    const moves = {
      'new': ['confirmed', 'cancelled'],
      'confirmed': ['shipping', 'cancelled'],
      'shipping': ['delivered', 'cancelled'],
    };
    final review = reviews.where((r) => r['orderId'] == o['id']).firstOrNull;
    return {
      for (final e in o.entries)
        if (!const {'buyer', 'seller', 'key'}.contains(e.key)) e.key: e.value,
      'actions': forShop ? (moves[o['status']] ?? const <String>[]) : (o['status'] == 'new' ? ['cancelled'] : const <String>[]),
      'review': review == null ? null : {..._reviewView(review), 'canEdit': !forShop && review['reply'] == null},
      'canReview': !forShop && review == null && _reviewOpen(o),
    };
  }

  /// A review may be written within 30 days of the hand-over.
  bool _reviewOpen(Map<String, dynamic> o) {
    if (o['status'] != 'delivered') return false;
    final handed = (o['events'] as List).cast<Map<String, dynamic>>().where((e) => e['status'] == 'delivered').lastOrNull;
    return handed != null && DateTime.now().difference(DateTime.parse(handed['at'] as String)) < const Duration(days: 30);
  }

  Map<String, dynamic> _orderSummary(Map<String, dynamic> o, {required bool forShop}) {
    final first = (o['items'] as List).first as Map<String, dynamic>;
    return {
      'id': o['id'],
      'number': o['number'],
      'status': o['status'],
      'shop': o['shop'],
      'total': o['total'],
      'itemCount': o['itemCount'],
      'firstItem': {'title': first['title'], 'photoUrl': first['photoUrl']},
      if (forShop) 'customerName': (o['customer'] as Map)['name'],
      'createdAt': o['createdAt'],
    };
  }

  void _event(Map<String, dynamic> o, String status, String actor, [String? note]) =>
      (o['events'] as List).add({'status': status, 'actor': actor, 'note': note, 'at': DateTime.now().toUtc().toIso8601String()});

  /// Cancelling gives the reserved goods back, as on the server.
  void _giveBack(Map<String, dynamic> o) {
    for (final item in (o['items'] as List).cast<Map<String, dynamic>>()) {
      final product =
          _visible.map((v) => v.$1).where((p) => p['id'] == item['productId']).firstOrNull ??
          products.values.expand((l) => l).where((p) => p['id'] == item['productId']).firstOrNull;
      if (product != null) product['stock'] = (product['stock'] as int) + (item['qty'] as int);
    }
  }

  http.Response _buyerOrders(http.Request r, String path, Map<String, dynamic> body, String? me) {
    if (me == null) return _error(401, 'unauthorized');
    final parts = path.split('/'); // ['', 'orders', id, 'cancel']
    if (path == '/orders' && r.method == 'POST') {
      final key = r.headers['Idempotency-Key'];
      orderKeys.add(key);
      final repeat = orders.where((o) => o['buyer'] == me && key != null && o['key'] == key).firstOrNull;
      if (repeat != null) return _json(200, _orderView(repeat, forShop: false));
      final items = (body['items'] as List).cast<Map<String, dynamic>>();
      final visible = {for (final (p, s) in _visible) p['id'] as String: (p, s)};
      final missing = [
        for (final i in items)
          if (!visible.containsKey(i['productId'])) i['productId'],
      ];
      if (missing.isNotEmpty) return _json(409, {'statusCode': 409, 'error': 'product_unavailable', 'message': 'x', 'productIds': missing});
      final shopsOf = {for (final i in items) visible[i['productId']]!.$2};
      if (shopsOf.length > 1) return _error(400, 'one_shop_per_order');
      final shop = shopsOf.single;
      if (shops[me] == shop) return _error(400, 'own_shop');
      for (final i in items) {
        final p = visible[i['productId']]!.$1;
        if ((i['qty'] as int) > (p['stock'] as int)) {
          return _json(409, {'statusCode': 409, 'error': 'out_of_stock', 'message': 'x', 'productId': p['id'], 'available': p['stock']});
        }
      }
      for (final i in items) {
        final p = visible[i['productId']]!.$1;
        p['stock'] = (p['stock'] as int) - (i['qty'] as int);
      }
      final lines = [
        for (final i in items)
          {
            'productId': i['productId'],
            'title': visible[i['productId']]!.$1['title'],
            'price': visible[i['productId']]!.$1['price'],
            'qty': i['qty'],
            'color': i['color'],
            'size': i['size'],
            'photoUrl': null,
          },
      ];
      _counter++;
      final order = <String, dynamic>{
        'id': 'o-$_counter',
        'number': ++_orderNumber,
        'status': 'new',
        'buyer': me,
        'seller': shops.entries.firstWhere((e) => e.value == shop).key,
        'key': key,
        'shop': {'id': shop['id'], 'name': shop['name'], 'logoUrl': shop['logoUrl']},
        'items': lines,
        'total': lines.fold<num>(0, (s, l) => s + (l['price'] as num) * (l['qty'] as int)),
        'itemCount': lines.fold<int>(0, (s, l) => s + (l['qty'] as int)),
        'customer': {
          'name': body['customerName'],
          'phone': body['customerPhone'],
          'address': body['address'],
          'comment': body['comment'] ?? '',
        },
        'cancelledBy': null,
        'cancelReason': null,
        'events': <Map<String, dynamic>>[],
        'createdAt': DateTime.now().toUtc().toIso8601String(),
      };
      _event(order, 'new', 'buyer');
      orders.insert(0, order);
      if (loseNextOrderAnswer) {
        loseNextOrderAnswer = false;
        throw http.ClientException('connection lost after the order was saved');
      }
      return _json(201, _orderView(order, forShop: false));
    }
    if (path == '/orders' && r.method == 'GET') {
      final mine = orders.where((o) => o['buyer'] == me).toList();
      return _json(200, {
        'items': [for (final o in mine) _orderSummary(o, forShop: false)],
        'hasMore': false,
        'total': mine.length,
      });
    }
    final order = parts.length >= 3 ? orders.where((o) => o['id'] == parts[2] && o['buyer'] == me).firstOrNull : null;
    if (order == null) return _error(404, 'not_found');
    if (parts.length == 3 && r.method == 'GET') return _json(200, _orderView(order, forShop: false));
    if (parts.length == 4 && parts[3] == 'review' && r.method == 'PUT') {
      final rating = body['rating'];
      if (rating is! int || rating < 1 || rating > 5) return _error(400, 'validation_failed');
      final text = (body['text'] as String? ?? '').trim();
      final existing = reviews.where((x) => x['orderId'] == order['id']).firstOrNull;
      if (order['status'] != 'delivered') return _error(409, 'review_not_allowed');
      if (existing != null) {
        if (existing['reply'] != null) return _error(409, 'review_locked');
        existing
          ..['rating'] = rating
          ..['text'] = text
          ..['edited'] = true;
        return _json(200, {..._reviewView(existing), 'canEdit': true});
      }
      if (!_reviewOpen(order)) return _error(409, 'review_not_allowed');
      return _json(200, {..._reviewView(addReview(order, rating, text: text)), 'canEdit': true});
    }
    if (parts.length == 4 && parts[3] == 'cancel' && r.method == 'POST') {
      if (order['status'] != 'new') return _error(409, 'invalid_status_change');
      order
        ..['status'] = 'cancelled'
        ..['cancelledBy'] = 'buyer'
        ..['cancelReason'] = body['reason'];
      _giveBack(order);
      _event(order, 'cancelled', 'buyer', body['reason'] as String?);
      return _json(200, _orderView(order, forShop: false));
    }
    return _error(404, 'not_found');
  }

  http.Response _shopOrders(String method, String path, Map<String, String> q, Map<String, dynamic> body, String? me) {
    if (me == null) return _error(401, 'session_expired');
    if (_users[me]!['role'] != 'seller' || shops[me] == null) return _error(403, 'forbidden');
    final mine = orders.where((o) => o['seller'] == me).toList();
    if (path == '/seller/orders/summary') {
      int count(String s) => mine.where((o) => o['status'] == s).length;
      return _json(200, {
        'new': count('new'),
        'confirmed': count('confirmed'),
        'shipping': count('shipping'),
        'active': count('new') + count('confirmed') + count('shipping'),
      });
    }
    if (path == '/seller/orders') {
      final status = q['status'];
      final list = mine.where((o) {
        if (status == null) return true;
        if (status == 'active') return const {'new', 'confirmed', 'shipping'}.contains(o['status']);
        return o['status'] == status;
      }).toList();
      return _json(200, {
        'items': [for (final o in list) _orderSummary(o, forShop: true)],
        'hasMore': false,
        'total': list.length,
      });
    }
    final id = path.split('/').last;
    final order = mine.where((o) => o['id'] == id).firstOrNull;
    if (order == null) return _error(404, 'not_found');
    if (method == 'GET') return _json(200, _orderView(order, forShop: true));
    if (method == 'PATCH') {
      final to = body['status'] as String;
      final allowed = _orderView(order, forShop: true)['actions'] as List;
      if (!allowed.contains(to)) return _error(409, 'invalid_status_change');
      if (to == 'cancelled') {
        final reason = (body['reason'] as String? ?? '').trim();
        if (reason.isEmpty) return _error(400, 'validation_failed');
        order
          ..['cancelledBy'] = 'seller'
          ..['cancelReason'] = reason;
        _giveBack(order);
      }
      order['status'] = to;
      _event(order, to, 'seller', to == 'cancelled' ? body['reason'] as String? : null);
      return _json(200, _orderView(order, forShop: true));
    }
    return _error(404, 'not_found');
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

  http.Response _seller(String method, String path, Map<String, dynamic> body, String? me, bool multipart, Map<String, String> q) {
    if (me == null) return _error(401, 'session_expired');
    if (_users[me]!['role'] != 'seller' || shops[me] == null) return _error(403, 'forbidden');
    final shop = shops[me]!;
    final list = products.putIfAbsent(me, () => []);
    shop['productCount'] = list.length;
    final parts = path.split('/'); // ['', 'seller', 'products', id, 'photos', photoId]
    Map<String, dynamic>? find(String id) => list.where((p) => p['id'] == id).firstOrNull;

    if (path == '/seller/shop') {
      if (method == 'PATCH') shop.addAll(body);
      return _json(200, _sellerShop(shop));
    }
    if (path == '/seller/plans' && method == 'GET') return _json(200, {'items': plans.where((p) => p['isActive'] == true).toList()});
    if (path == '/seller/stats' && method == 'GET') return _json(200, _sellerStats(me, shop));
    if (path == '/seller/reviews' && method == 'GET') {
      final mine = _reviewsOfShop(shop['id']).toList();
      final waiting = mine.where((x) => x['reply'] == null && x['hidden'] != true).toList();
      return _json(200, {..._reviewsPage(q['unanswered'] == 'true' ? waiting : mine, q, _shopReviewView), 'unanswered': waiting.length});
    }
    final answer = RegExp(r'^/seller/reviews/([^/]+)/reply$').firstMatch(path);
    if (answer != null && method == 'POST') {
      final review = _reviewsOfShop(shop['id']).where((x) => x['id'] == answer[1]).firstOrNull;
      if (review == null) return _error(404, 'not_found');
      if (review['reply'] != null) return _error(409, 'already_replied');
      final text = (body['text'] as String? ?? '').trim();
      if (text.isEmpty) return _error(400, 'validation_failed');
      review
        ..['reply'] = text
        ..['repliedAt'] = DateTime.now().toUtc().toIso8601String();
      return _json(201, _shopReviewView(review));
    }
    if (path == '/seller/shop/logo' && method == 'POST') {
      uploads++;
      shop['logoUrl'] = '/bazar-media/logos/${++_counter}.webp';
      return _json(200, _sellerShop(shop));
    }
    if (path == '/seller/products') {
      if (method == 'GET') return _json(200, {'items': list, 'total': list.length});
      if ((body['price'] as num) <= 0) return _error(400, 'validation_failed');
      final limit = planOf(shop)['productLimit'] as int?;
      if (limit != null && list.length >= limit) {
        return _json(403, {
          'statusCode': 403,
          'error': 'plan_limit',
          'message': 'plan_limit',
          'limit': limit,
          'planId': planOf(shop)['id'],
        });
      }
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
        if (body['visible'] == true && product['moderation'] != null) return _error(403, 'product_moderated');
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

  /// Text fields of a multipart form (enough for the banner form). File parts don't match: their
  /// name is followed by "; filename=…", not by the end of the line.
  static Map<String, String> _fields(http.Request r) {
    final text = latin1.decode(r.bodyBytes);
    final field = RegExp(r'name="([^"]+)"\r\n(?:[^\r\n]+\r\n)*\r\n([^\r]*)\r\n', caseSensitive: false);
    return {for (final m in field.allMatches(text)) m[1]!: utf8.decode(latin1.encode(m[2]!))};
  }

  http.Response _admin(
    String method,
    String path,
    Map<String, dynamic> body,
    String? me,
    Map<String, String> q,
    Map<String, String>? form,
  ) {
    if (me == null) return _error(401, 'session_expired');
    if (_users[me]!['role'] != 'owner') return _error(403, 'forbidden');
    final owned = _ownerPanel(method, path, body, q, form);
    if (owned != null) return owned;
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

  String? _shopName(String? shopId) {
    final shop = shops.values.where((s) => s['id'] == shopId).firstOrNull;
    return shop == null ? null : shop['name'] as String;
  }

  String? _phoneOfShop(String shopId) => shops.entries.where((e) => e.value['id'] == shopId).map((e) => e.key).firstOrNull;

  Map<String, dynamic> _adminShop(String phone, Map<String, dynamic> shop, {bool detail = false}) => {
    'id': shop['id'],
    'name': shop['name'],
    'logoUrl': shop['logoUrl'],
    'owner': {'id': _users[phone]?['id'], 'name': _users[phone]?['name'], 'phone': phone},
    'status': shop['status'],
    'plan': planOf(shop),
    'founder': shop['founder'] ?? false,
    'verified': shop['verified'] ?? false,
    'code': shop['code'],
    'rating': _rating(_reviewsOfShop(shop['id'])),
    'subscription': subscriptionOf(shop),
    'productCount': (products[phone] ?? const []).length,
    'createdAt': '2026-11-01T00:00:00.000Z',
    if (detail) 'payments': payments[shop['id']] ?? const [],
  };

  Map<String, dynamic> _defaultStats() => {
    'users': {'total': _users.length, 'buyers': 0, 'sellers': shops.length, 'newToday': 0, 'newWeek': 0, 'blocked': 0},
    'shops': {
      'total': shops.length,
      for (final state in ['paid', 'ending', 'grace', 'expired', 'blocked', 'pending'])
        state: shops.values.where((s) => subscriptionOf(s)['state'] == state).length,
      'founders': shops.values.where((s) => s['founder'] == true).length,
    },
    'products': {'visible': 0, 'hiddenByOwner': 0},
    'orders': {'today': orders.length, 'week': orders.length, 'month': orders.length, 'deliveredMonth': 0, 'deliveredMonthAmount': 0},
    'ordersByDay': [
      for (var i = 13; i >= 0; i--)
        {
          'day': DateTime.now().subtract(Duration(days: i)).toIso8601String().substring(0, 10),
          'orders': i == 0 ? orders.length : 0,
          'amount': 0,
        },
    ],
    'revenueByMonth': [
      for (var i = 5; i >= 0; i--)
        {'month': DateTime(DateTime.now().year, DateTime.now().month - i).toIso8601String().substring(0, 7), 'amount': 0, 'payments': 0},
    ],
    'revenue': {'thisMonth': 0, 'lastMonth': 0, 'total': 0},
    'reports': {'open': ownerReports.where((r) => r['status'] == 'open').length},
  };

  http.Response? _ownerPanel(String method, String path, Map<String, dynamic> body, Map<String, String> q, Map<String, String>? form) {
    final parts = path.split('/'); // ['', 'admin', 'shops', id, 'payments', paymentId]
    if (path == '/admin/stats' && method == 'GET') return _json(200, stats ?? _defaultStats());

    if (path == '/admin/shops' && method == 'GET') {
      final search = (q['search'] ?? '').toLowerCase();
      final items = [for (final e in shops.entries) _adminShop(e.key, e.value)]
          .where((s) => q['state'] == null || (s['subscription'] as Map)['state'] == q['state'])
          .where((s) => (s['name'] as String).toLowerCase().contains(search))
          .toList();
      return _json(200, {'items': items, 'total': items.length, 'founders': shops.values.where((s) => s['founder'] == true).length});
    }
    if (parts.length >= 4 && parts[2] == 'shops') {
      final phone = _phoneOfShop(parts[3]);
      if (phone == null) return _error(404, 'not_found');
      final shop = shops[phone]!;
      final list = payments.putIfAbsent(shop['id'] as String, () => []);
      if (parts.length == 4 && method == 'GET') return _json(200, _adminShop(phone, shop, detail: true));
      if (parts.length == 4 && method == 'PATCH') {
        for (final (from, to) in [('status', 'status'), ('planId', 'planId'), ('founder', 'founder'), ('verified', 'verified')]) {
          if (body[from] != null) shop[to] = body[from];
        }
        return _json(200, _adminShop(phone, shop, detail: true));
      }
      if (parts.length == 5 && parts[4] == 'payments' && method == 'POST') {
        final now = DateTime.now().toUtc();
        final until = DateTime.parse(shop['subscriptionUntil'] as String);
        final from = until.isAfter(now) ? until : now;
        final to = DateTime.utc(from.year, from.month + (body['months'] as int), from.day, from.hour, from.minute);
        _counter++;
        list.insert(0, {
          'id': 'pay-$_counter',
          'planId': body['planId'],
          'months': body['months'],
          'amount': body['amount'],
          'method': body['method'],
          'note': body['note'] ?? '',
          'paidFrom': from.toIso8601String(),
          'paidUntil': to.toIso8601String(),
          'cancelled': false,
          'createdAt': now.toIso8601String(),
          '_previousUntil': shop['subscriptionUntil'],
          '_previousPlan': shop['planId'] ?? 'trial',
        });
        shop['subscriptionUntil'] = to.toIso8601String();
        shop['planId'] = body['planId'];
        return _json(201, _adminShop(phone, shop, detail: true));
      }
      if (parts.length == 6 && parts[4] == 'payments' && method == 'DELETE') {
        final latest = list.where((p) => p['cancelled'] != true).firstOrNull;
        if (latest == null || latest['id'] != parts[5]) return _error(409, 'payment_not_latest');
        latest['cancelled'] = true;
        shop['subscriptionUntil'] = latest['_previousUntil'];
        shop['planId'] = latest['_previousPlan'];
        return _json(200, _adminShop(phone, shop, detail: true));
      }
    }

    if (path == '/admin/broadcasts' && method == 'GET') {
      Map<String, dynamic> audience(String group, String role) {
        final last = broadcasts.where((b) => b['audience'] == group).firstOrNull;
        final next = last == null ? null : DateTime.parse(last['createdAt'] as String).add(const Duration(hours: 24));
        return {
          'accounts': _users.values.where((u) => u['role'] == role).length,
          'nextAt': next != null && next.isAfter(DateTime.now()) ? next.toUtc().toIso8601String() : null,
        };
      }

      return _json(200, {
        'items': broadcasts,
        'audiences': {'sellers': audience('sellers', 'seller'), 'buyers': audience('buyers', 'buyer')},
      });
    }
    if (path == '/admin/broadcasts' && method == 'POST') {
      final group = body['audience'] as String;
      final last = broadcasts.where((b) => b['audience'] == group).firstOrNull;
      if (last != null && DateTime.now().difference(DateTime.parse(last['createdAt'] as String)) < const Duration(hours: 24)) {
        return _json(429, {'statusCode': 429, 'error': 'broadcast_too_soon', 'message': 'x', 'retryAfterSeconds': 3600});
      }
      _counter++;
      final sent = <String, dynamic>{
        'id': 'bc-$_counter',
        'audience': group,
        'title': (body['title'] as String).trim(),
        'body': (body['body'] as String).trim(),
        'createdAt': DateTime.now().toUtc().toIso8601String(),
        'recipients': _users.values.where((u) => u['role'] == (group == 'sellers' ? 'seller' : 'buyer')).length,
        'pushed': 0,
      };
      broadcasts.insert(0, sent);
      // Like realtime.sendAll: every open app hears it, each decides whether it is for its group.
      for (final phone in sockets.keys.toList()) {
        push(phone, {'t': 'announcement', 'audience': group});
      }
      return _json(201, sent);
    }
    if (path == '/admin/plans' && method == 'GET') return _json(200, {'items': plans});
    if (parts.length == 4 && parts[2] == 'plans' && method == 'PATCH') {
      final plan = plans.where((p) => p['id'] == parts[3]).firstOrNull;
      if (plan == null) return _error(404, 'not_found');
      plan.addAll(body);
      return _json(200, plan);
    }
    if (path == '/admin/settings') {
      if (method == 'PATCH') settings.addAll(body);
      return _json(200, settings);
    }

    Map<String, dynamic> listed(Map<String, dynamic> r) => {...r}..remove('chat');
    if (path == '/admin/reports' && method == 'GET') {
      final closed = q['status'] == 'closed';
      final items = [
        for (final r in ownerReports)
          if ((r['status'] == 'open') != closed) listed(r),
      ];
      return _json(200, {'items': items, 'total': items.length, 'open': ownerReports.where((r) => r['status'] == 'open').length});
    }
    if (parts.length >= 4 && parts[2] == 'reports') {
      final report = ownerReports.where((r) => r['id'] == parts[3]).firstOrNull;
      if (report == null) return _error(404, 'not_found');
      if (parts.length == 4 && method == 'GET') return _json(200, report);
      if (parts.length == 5 && parts[4] == 'resolve' && method == 'POST') {
        if (report['status'] != 'open') return _error(409, 'report_closed');
        resolutions.add({'id': report['id'], ...body});
        const results = {
          'dismiss': 'dismissed',
          'hide_product': 'product_hidden',
          'block_shop': 'shop_blocked',
          'block_user': 'user_blocked',
          'hide_review': 'review_hidden',
        };
        if (body['action'] == 'hide_review') {
          final review = reviews.where((x) => x['id'] == report['targetId']).firstOrNull;
          review?['hidden'] = true;
          ((report['target'] as Map?)?['review'] as Map?)?['hidden'] = true;
        }
        report
          ..['status'] = body['action'] == 'dismiss' ? 'dismissed' : 'resolved'
          ..['resolution'] = results[body['action']]
          ..['ownerNote'] = body['note'] ?? ''
          ..['actions'] = <String>[]
          ..['resolvedAt'] = DateTime.now().toUtc().toIso8601String();
        return _json(200, listed(report));
      }
    }

    if (path == '/admin/products/hidden' && method == 'GET') {
      return _json(200, {
        'items': [
          for (final e in products.entries)
            for (final p in e.value)
              if (p['moderation'] != null)
                {
                  'id': p['id'],
                  'title': p['title'],
                  'photoUrl': null,
                  'shop': {'id': shops[e.key]!['id'], 'name': shops[e.key]!['name']},
                  'reason': (p['moderation'] as Map)['reason'],
                  'hiddenAt': '2026-11-20T10:00:00.000Z',
                },
        ],
      });
    }
    final unhide = RegExp(r'^/admin/products/([^/]+)/unhide$').firstMatch(path);
    if (unhide != null && method == 'POST') {
      final product = products.values.expand((l) => l).where((p) => p['id'] == unhide[1] && p['moderation'] != null).firstOrNull;
      if (product == null) return _error(404, 'not_found');
      product.remove('moderation');
      return _json(200, {'ok': true});
    }

    if (path == '/admin/categories') {
      if (method == 'GET') {
        return _json(200, {
          'items': ownerCategories,
          'icons': [
            'checkroom',
            'directions_walk',
            'smartphone',
            'headphones',
            'chair',
            'toys',
            'spa',
            'watch',
            'category',
            'sports_soccer',
            'pets',
          ],
        });
      }
      if (method == 'POST') {
        _counter++;
        final created = {'id': 'c-$_counter', 'parentId': null, ...body, 'sort': 100 + _counter, 'isActive': true, 'productCount': 0};
        ownerCategories.add(created);
        return _json(201, created);
      }
    }
    if (parts.length == 4 && parts[2] == 'categories') {
      final category = ownerCategories.where((c) => c['id'] == parts[3]).firstOrNull;
      if (category == null) return _error(404, 'not_found');
      if (method == 'PATCH') {
        category.addAll(body);
        return _json(200, category);
      }
      if (method == 'DELETE') {
        if ((category['productCount'] as int) > 0) return _error(409, 'category_in_use');
        ownerCategories.remove(category);
        return http.Response('', 204);
      }
    }

    if (path == '/admin/banners') {
      if (method == 'GET') return _json(200, {'items': banners});
      if (method == 'POST' && form != null) {
        _counter++;
        final linkType = form['linkType'] ?? 'none';
        final banner = {
          'id': 'b-$_counter',
          'imageUrl': '/bazar-media/banners/$_counter.webp',
          'thumbUrl': '/bazar-media/banners/${_counter}_t.webp',
          'width': 1200,
          'height': 600,
          'linkType': linkType,
          'linkId': form['linkId'],
          'title': form['title'] ?? '',
          'sort': (banners.length + 1) * 10,
          'isActive': true,
          'linkWorks': true,
          'shopName': linkType == 'shop' ? _shopName(form['linkId']) : null,
        };
        banners.add(banner);
        return _json(201, banner);
      }
    }
    if (parts.length == 4 && parts[2] == 'banners') {
      final banner = banners.where((b) => b['id'] == parts[3]).firstOrNull;
      if (banner == null) return _error(404, 'not_found');
      if (method == 'PATCH') {
        banner.addAll(body);
        banners.sort((a, b) => (a['sort'] as int).compareTo(b['sort'] as int));
        return _json(200, banner);
      }
      if (method == 'DELETE') {
        banners.remove(banner);
        return http.Response('', 204);
      }
    }

    if (path == '/admin/users' && method == 'GET') {
      final search = (q['search'] ?? '').toLowerCase();
      final items = [
        for (final u in _users.values)
          if ((q['role'] == null || u['role'] == q['role']) && (u['name'] as String).toLowerCase().contains(search))
            {
              'id': u['id'],
              'role': u['role'],
              'name': u['name'],
              'phone': u['phone'],
              'isBlocked': u['isBlocked'] ?? false,
              'createdAt': '2026-11-01T00:00:00.000Z',
            },
      ];
      return _json(200, {'items': items, 'total': items.length});
    }
    final userIps = RegExp(r'^/admin/users/([^/]+)/ips$').firstMatch(path);
    if (userIps != null && method == 'GET') {
      ipViews++;
      return _json(200, {'items': ipEvents[userIps[1]] ?? const <Map<String, dynamic>>[]});
    }
    final userAction = RegExp(r'^/admin/users/([^/]+)/(block|unblock|reset-password)$').firstMatch(path);
    if (userAction != null && method == 'POST') {
      final user = _users.values.where((u) => u['id'] == userAction[1]).firstOrNull;
      if (user == null) return _error(404, 'not_found');
      if (user['role'] == 'owner') return _error(403, 'cannot_change_owner');
      if (userAction[2] == 'reset-password') return _json(200, {'temporaryPassword': 'Temp-4821-kq'});
      user['isBlocked'] = userAction[2] == 'block';
      return http.Response('', 204);
    }
    return null;
  }

  // ---- chat -------------------------------------------------------------------------------------

  /// A fake WebSocket: signs in with the first frame, answers "ready", forwards typing and acks.
  WebSocketChannel connectSocket(Uri uri) {
    final (client, server) = fakes();
    String? phone;
    server.events.listen((event) {
      if (event is CloseReceived) {
        sockets[phone]?.remove(server);
        return;
      }
      if (event is! TextDataReceived) return;
      final frame = jsonDecode(event.text) as Map<String, dynamic>;
      if (phone == null) {
        phone = frame['t'] == 'auth' ? _access[frame['token']] : null;
        if (phone == null) {
          unawaited(server.close(4401, 'unauthorized'));
          return;
        }
        sockets.putIfAbsent(phone!, () => []).add(server);
        server.sendText(jsonEncode({'t': 'ready'}));
        return;
      }
      socketFrames.add(frame);
      final chat = chats[frame['conversationId']];
      if (chat == null || !_inChat(chat, phone!)) return;
      if (frame['t'] == 'typing') push(_peerOf(chat, phone!), {'t': 'typing', 'conversationId': chat['id']});
      if (frame['t'] == 'delivered') _mark(chat, phone!, delivered: frame['seq'] as int);
    });
    return AdapterWebSocketChannel(client);
  }

  /// Sends an event to every open connection of [phone].
  void push(String phone, Map<String, dynamic> event) {
    for (final socket in List.of(sockets[phone] ?? const <WebSocket>[])) {
      try {
        socket.sendText(jsonEncode(event));
      } catch (_) {
        sockets[phone]?.remove(socket);
      }
    }
  }

  /// Closes the server side of [phone]'s connections (a dropped network).
  Future<void> dropSockets(String phone, {int code = 1006}) async {
    for (final socket in List.of(sockets[phone] ?? const <WebSocket>[])) {
      await socket.close(code == 1006 ? 4000 : code, 'dropped');
    }
    sockets.remove(phone);
  }

  bool _inChat(Map<String, dynamic> c, String phone) => c['buyer'] == phone || c['seller'] == phone;
  String _peerOf(Map<String, dynamic> c, String phone) => c['buyer'] == phone ? c['seller'] as String : c['buyer'] as String;
  String _sideOf(Map<String, dynamic> c, String phone) => c['buyer'] == phone ? 'buyer' : 'shop';

  Map<String, dynamic> _openChat(String buyer, String seller) {
    final existing = chats.values.where((c) => c['buyer'] == buyer && c['seller'] == seller).firstOrNull;
    if (existing != null) return existing;
    _counter++;
    final chat = <String, dynamic>{
      'id': 'c-$_counter',
      'buyer': buyer,
      'seller': seller,
      'messages': <Map<String, dynamic>>[],
      'buyerRead': 0,
      'buyerDelivered': 0,
      'shopRead': 0,
      'shopDelivered': 0,
      'blockedByBuyer': false,
      'blockedByShop': false,
    };
    chats[chat['id'] as String] = chat;
    return chat;
  }

  /// A message as one side sees it.
  Map<String, dynamic> _messageView(Map<String, dynamic> chat, Map<String, dynamic> m, String viewer) {
    final mine = m['side'] == _sideOf(chat, viewer);
    return {...m, 'fromMe': mine, 'clientId': mine ? m['clientId'] : null};
  }

  Map<String, dynamic> threadView(Map<String, dynamic> c, String viewer) {
    final buyer = c['buyer'] == viewer;
    final messages = c['messages'] as List<Map<String, dynamic>>;
    final last = messages.lastOrNull;
    final shop = shops[c['seller']]!;
    final myRead = (buyer ? c['buyerRead'] : c['shopRead']) as int;
    return {
      'id': c['id'],
      'side': buyer ? 'buyer' : 'shop',
      'peer': buyer
          ? {'name': shop['name'], 'logoUrl': shop['logoUrl'], 'shopId': shop['id']}
          : {'name': _users[c['buyer']]!['name'], 'logoUrl': null, 'shopId': null},
      'last': last == null
          ? null
          : {
              'seq': last['seq'],
              'kind': last['kind'],
              'text': last['text'],
              'card': last['product'] != null ? 'product' : (last['order'] != null ? 'order' : null),
              'fromMe': last['side'] == (buyer ? 'buyer' : 'shop'),
              'at': last['createdAt'],
            },
      'unread': messages.length - myRead,
      'lastSeq': messages.length,
      'myReadSeq': myRead,
      'peerDeliveredSeq': buyer ? c['shopDelivered'] : c['buyerDelivered'],
      'peerReadSeq': buyer ? c['shopRead'] : c['buyerRead'],
      'blockedByMe': buyer ? c['blockedByBuyer'] : c['blockedByShop'],
      'blockedByPeer': buyer ? c['blockedByShop'] : c['blockedByBuyer'],
      'shopActive': shop['status'] != 'blocked',
      'updatedAt': last?['createdAt'],
    };
  }

  /// Moves [phone]'s marks forward and tells the other side (like the real server).
  void _mark(Map<String, dynamic> c, String phone, {int? delivered, int? read}) {
    final side = _sideOf(c, phone) == 'buyer' ? 'buyer' : 'shop';
    final last = (c['messages'] as List).length;
    var changed = false;
    if (read != null && read.clamp(0, last) > (c['${side}Read'] as int)) {
      c['${side}Read'] = read.clamp(0, last);
      changed = true;
    }
    final d = delivered ?? read;
    if (d != null && d.clamp(0, last) > (c['${side}Delivered'] as int)) {
      c['${side}Delivered'] = d.clamp(0, last);
      changed = true;
    }
    if ((c['${side}Read'] as int) > (c['${side}Delivered'] as int)) c['${side}Delivered'] = c['${side}Read'];
    if (!changed) return;
    push(_peerOf(c, phone), {
      't': 'receipt',
      'conversationId': c['id'],
      'deliveredSeq': c['${side}Delivered'],
      'readSeq': c['${side}Read'],
    });
    if (read != null) push(phone, {'t': 'read', 'conversationId': c['id'], 'seq': c['${side}Read']});
  }

  /// Opens the conversation of [buyer] with [seller]'s shop and returns its id (tests).
  String openChat(String buyer, String seller) => _openChat(buyer, seller)['id'] as String;

  /// [phone] has read (and so received) everything up to [seq] (the other person in a test).
  void readAs(String chatId, String phone, int seq) => _mark(chats[chatId]!, phone, read: seq);

  /// A message written by the fake server itself on behalf of [phone] (the other person in a test).
  Map<String, dynamic> postMessage(String chatId, String phone, {String text = '', Map<String, dynamic>? media}) =>
      _addMessage(chats[chatId]!, phone, {'clientId': 'srv-${_counter + 1}', 'text': text}, media: media);

  Map<String, dynamic> _addMessage(Map<String, dynamic> c, String phone, Map<String, dynamic> body, {Map<String, dynamic>? media}) {
    final messages = c['messages'] as List<Map<String, dynamic>>;
    final side = _sideOf(c, phone);
    Map<String, dynamic>? product;
    if (body['productId'] != null) {
      final found = _visible.where((v) => v.$1['id'] == body['productId']).firstOrNull;
      if (found != null) {
        product = {'id': found.$1['id'], 'title': found.$1['title'], 'price': found.$1['price'], 'photoUrl': null, 'available': true};
      }
    }
    Map<String, dynamic>? order;
    if (body['orderId'] != null) {
      final o = orders.where((o) => o['id'] == body['orderId']).firstOrNull;
      if (o != null) order = {'id': o['id'], 'number': o['number'], 'status': o['status'], 'total': o['total']};
    }
    _counter++;
    final m = <String, dynamic>{
      'id': 'm-$_counter',
      'conversationId': c['id'],
      'seq': messages.length + 1,
      'side': side,
      'kind': media?['kind'] ?? 'text',
      'text': (body['text'] as String? ?? '').trim(),
      'media': media,
      'product': product,
      'order': order,
      'clientId': body['clientId'],
      'createdAt': DateTime.now().toUtc().toIso8601String(),
    };
    messages.add(m);
    c['${side}Read'] = m['seq'];
    c['${side}Delivered'] = m['seq'];
    for (final who in [c['buyer'] as String, c['seller'] as String]) {
      push(who, {'t': 'message', 'conversationId': c['id'], 'message': _messageView(c, m, who)});
    }
    return m;
  }

  http.Response _chats(http.Request r, String path, Map<String, dynamic> body, String? me) {
    if (me == null) return _error(401, 'unauthorized');
    final method = r.method;
    if (path == '/seller/chats' && method == 'POST') {
      final order = orders.where((o) => o['id'] == body['orderId'] && o['seller'] == me).firstOrNull;
      if (order == null) return _error(404, 'not_found');
      return _json(200, threadView(_openChat(order['buyer'] as String, me), me));
    }
    if (path == '/chats' && method == 'GET') {
      final mine = chats.values.where((c) => _inChat(c, me) && (c['messages'] as List).isNotEmpty).toList()
        ..sort(
          (a, b) => ((b['messages'] as List).last['createdAt'] as String).compareTo((a['messages'] as List).last['createdAt'] as String),
        );
      for (final c in mine) {
        _mark(c, me, delivered: (c['messages'] as List).length);
      }
      return _json(200, {
        'items': [for (final c in mine) threadView(c, me)],
        'hasMore': false,
      });
    }
    if (path == '/chats/unread') {
      final n = chats.values.where((c) => _inChat(c, me) && threadView(c, me)['unread'] as int > 0).length;
      return _json(200, {'conversations': n});
    }
    if (path == '/chats' && method == 'POST') {
      final entry = shops.entries.where((e) => e.value['id'] == body['shopId']).firstOrNull;
      if (entry == null) return _error(404, 'not_found');
      if (entry.key == me) return _error(400, 'own_shop');
      return _json(200, threadView(_openChat(me, entry.key), me));
    }
    final parts = path.split('/'); // ['', 'chats', id, …]
    final chat = chats[parts[2]];
    if (chat == null || !_inChat(chat, me)) return _error(404, 'not_found');
    final rest = parts.length > 3 ? parts[3] : '';
    final messages = chat['messages'] as List<Map<String, dynamic>>;
    switch ((method, rest)) {
      case ('GET', ''):
        return _json(200, threadView(chat, me));
      case ('GET', 'messages'):
        final q = r.url.queryParameters;
        final limit = int.tryParse(q['limit'] ?? '') ?? 50;
        List<Map<String, dynamic>> page;
        bool hasMore;
        if (q['after'] != null) {
          final after = int.parse(q['after']!);
          final newer = messages.where((m) => (m['seq'] as int) > after).toList();
          page = newer.take(limit).toList();
          hasMore = newer.length > limit;
        } else {
          final before = int.tryParse(q['before'] ?? '') ?? messages.length + 1;
          final older = messages.where((m) => (m['seq'] as int) < before).toList();
          page = older.length > limit ? older.sublist(older.length - limit) : older;
          hasMore = older.length > limit;
        }
        if (page.isNotEmpty) _mark(chat, me, delivered: page.last['seq'] as int);
        final view = threadView(chat, me);
        return _json(200, {
          'items': [for (final m in page) _messageView(chat, m, me)],
          'hasMore': hasMore,
          'lastSeq': messages.length,
          'peerDeliveredSeq': view['peerDeliveredSeq'],
          'peerReadSeq': view['peerReadSeq'],
        });
      case ('POST', 'messages'):
        final repeat = messages.where((m) => m['clientId'] == body['clientId'] && m['side'] == _sideOf(chat, me)).firstOrNull;
        if (repeat != null) return _json(200, _messageView(chat, repeat, me));
        if (chat['blockedByBuyer'] == true || chat['blockedByShop'] == true) return _error(403, 'chat_blocked');
        Map<String, dynamic>? media;
        if (body['mediaId'] != null) {
          media = uploadedMedia[body['mediaId']];
          if (media == null) return _error(400, 'invalid_media');
        }
        if ((body['text'] as String? ?? '').trim().isEmpty && media == null && body['productId'] == null && body['orderId'] == null) {
          return _error(400, 'validation_failed');
        }
        final m = _addMessage(chat, me, body, media: media);
        if (loseNextMessageAnswer) {
          loseNextMessageAnswer = false;
          throw http.ClientException('connection lost');
        }
        return _json(201, _messageView(chat, m, me));
      case ('POST', 'read'):
        _mark(chat, me, read: body['seq'] as int);
        return _json(200, {'readSeq': chat['${_sideOf(chat, me)}Read']});
      case ('POST', 'block') || ('DELETE', 'block'):
        chat[_sideOf(chat, me) == 'buyer' ? 'blockedByBuyer' : 'blockedByShop'] = method == 'POST';
        push(chat['buyer'] as String, {'t': 'conversation', 'conversationId': chat['id']});
        push(chat['seller'] as String, {'t': 'conversation', 'conversationId': chat['id']});
        return _json(200, threadView(chat, me));
      case ('POST', 'media'):
        chatUploads++;
        final text = latin1.decode(r.bodyBytes, allowInvalid: true);
        final kind = RegExp(r'name="kind"\r\n\r\n(\w+)').firstMatch(text)?[1] ?? 'photo';
        final duration = int.tryParse(RegExp(r'name="durationMs"\r\n\r\n(\d+)').firstMatch(text)?[1] ?? '');
        _counter++;
        final id = 'md-$_counter';
        final media = <String, dynamic>{
          'id': id,
          'kind': kind,
          'url': '/api/v1/chat-media/$id/file?e=1&s=x',
          'thumbUrl': kind == 'voice' ? null : '/api/v1/chat-media/$id/thumb?e=1&s=x',
          'mime': kind == 'voice' ? 'audio/mp4' : (kind == 'video' ? 'video/mp4' : 'image/webp'),
          'bytes': r.bodyBytes.length,
          'width': kind == 'voice' ? null : 1280,
          'height': kind == 'voice' ? null : 960,
          'durationMs': duration,
          'deleted': false,
        };
        uploadedMedia[id] = media;
        return _json(201, media);
    }
    return _error(404, 'not_found');
  }

  /// Files uploaded to chats, by id.
  final Map<String, Map<String, dynamic>> uploadedMedia = {};
}
