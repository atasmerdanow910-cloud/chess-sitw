import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/api/api_client.dart';
import 'reviews_remote.dart';
import 'catalog.dart' show Paged;
import 'models.dart';

/// The server's names of order statuses ("new" is [OrderStatus.created] in the app).
OrderStatus orderStatusFromApi(String s) => switch (s) {
  'new' => OrderStatus.created,
  'confirmed' => OrderStatus.confirmed,
  'shipping' => OrderStatus.shipping,
  'delivered' => OrderStatus.delivered,
  _ => OrderStatus.cancelled,
};

String orderStatusToApi(OrderStatus s) => switch (s) {
  OrderStatus.created => 'new',
  OrderStatus.confirmed => 'confirmed',
  OrderStatus.shipping => 'shipping',
  OrderStatus.delivered => 'delivered',
  OrderStatus.cancelled => 'cancelled',
};

@immutable
class RemoteOrderItem {
  const RemoteOrderItem({
    required this.title,
    required this.price,
    required this.qty,
    this.color,
    this.size,
    this.photoUrl,
    required this.productId,
  });

  factory RemoteOrderItem.fromJson(Map<String, dynamic> j) => RemoteOrderItem(
    productId: j['productId'] as String,
    title: j['title'] as String,
    price: j['price'] as num,
    qty: (j['qty'] as num).toInt(),
    color: j['color'] as String?,
    size: j['size'] as String?,
    photoUrl: j['photoUrl'] as String?,
  );

  final String productId;
  final String title;

  /// Manat at the moment of ordering.
  final num price;
  final int qty;
  final String? color;
  final String? size;
  final String? photoUrl;

  num get total => price * qty;
}

/// One step of an order's history: who moved it where, and when.
@immutable
class RemoteOrderEvent {
  const RemoteOrderEvent({required this.status, required this.byShop, required this.at, this.note});

  factory RemoteOrderEvent.fromJson(Map<String, dynamic> j) => RemoteOrderEvent(
    status: orderStatusFromApi(j['status'] as String),
    byShop: j['actor'] == 'seller',
    note: j['note'] as String?,
    at: DateTime.parse(j['at'] as String).toLocal(),
  );

  final OrderStatus status;
  final bool byShop;
  final String? note;
  final DateTime at;
}

/// An order as the server keeps it. [actions] are the moves the viewer may make right now.
@immutable
class RemoteOrder {
  const RemoteOrder({
    required this.id,
    required this.number,
    required this.status,
    required this.shopId,
    required this.shopName,
    this.shopLogoUrl,
    required this.items,
    required this.total,
    required this.itemCount,
    required this.customerName,
    required this.customerPhone,
    required this.address,
    required this.comment,
    this.cancelledByShop,
    this.cancelReason,
    required this.events,
    required this.createdAt,
    required this.actions,
    this.review,
    this.canReview = false,
  });

  factory RemoteOrder.fromJson(Map<String, dynamic> j) {
    final shop = j['shop'] as Map<String, dynamic>;
    final customer = j['customer'] as Map<String, dynamic>;
    return RemoteOrder(
      id: j['id'] as String,
      number: (j['number'] as num).toInt(),
      status: orderStatusFromApi(j['status'] as String),
      shopId: shop['id'] as String,
      shopName: shop['name'] as String,
      shopLogoUrl: shop['logoUrl'] as String?,
      items: [for (final i in j['items'] as List) RemoteOrderItem.fromJson(i as Map<String, dynamic>)],
      total: j['total'] as num,
      itemCount: (j['itemCount'] as num).toInt(),
      customerName: customer['name'] as String,
      customerPhone: customer['phone'] as String,
      address: customer['address'] as String,
      comment: customer['comment'] as String? ?? '',
      cancelledByShop: j['cancelledBy'] == null ? null : j['cancelledBy'] == 'seller',
      cancelReason: j['cancelReason'] as String?,
      events: [for (final e in j['events'] as List) RemoteOrderEvent.fromJson(e as Map<String, dynamic>)],
      createdAt: DateTime.parse(j['createdAt'] as String).toLocal(),
      actions: [for (final a in j['actions'] as List) orderStatusFromApi(a as String)],
      review: j['review'] == null ? null : ReviewInfo.fromJson(j['review'] as Map<String, dynamic>),
      canReview: j['canReview'] as bool? ?? false,
    );
  }

  final String id;
  final int number;
  final OrderStatus status;
  final String shopId;
  final String shopName;
  final String? shopLogoUrl;
  final List<RemoteOrderItem> items;
  final num total;
  final int itemCount;
  final String customerName;
  final String customerPhone;
  final String address;
  final String comment;

  /// Null while the order is not cancelled.
  final bool? cancelledByShop;
  final String? cancelReason;
  final List<RemoteOrderEvent> events;
  final DateTime createdAt;
  final List<OrderStatus> actions;

  /// The buyer's review of this order (day 8), with the shop's answer.
  final ReviewInfo? review;

  /// The buyer may write a review now: handed over less than 30 days ago.
  final bool canReview;
}

/// A line of an orders list: enough for the card, the rest comes with the order page.
@immutable
class RemoteOrderSummary {
  const RemoteOrderSummary({
    required this.id,
    required this.number,
    required this.status,
    required this.shopName,
    required this.total,
    required this.itemCount,
    this.firstTitle,
    this.firstPhotoUrl,
    this.customerName,
    required this.createdAt,
  });

  factory RemoteOrderSummary.fromJson(Map<String, dynamic> j) {
    final first = j['firstItem'] as Map<String, dynamic>?;
    return RemoteOrderSummary(
      id: j['id'] as String,
      number: (j['number'] as num).toInt(),
      status: orderStatusFromApi(j['status'] as String),
      shopName: (j['shop'] as Map<String, dynamic>)['name'] as String,
      total: j['total'] as num,
      itemCount: (j['itemCount'] as num).toInt(),
      firstTitle: first?['title'] as String?,
      firstPhotoUrl: first?['photoUrl'] as String?,
      customerName: j['customerName'] as String?,
      createdAt: DateTime.parse(j['createdAt'] as String).toLocal(),
    );
  }

  final String id;
  final int number;
  final OrderStatus status;
  final String shopName;
  final num total;
  final int itemCount;
  final String? firstTitle;
  final String? firstPhotoUrl;

  /// Only in the shop's list.
  final String? customerName;
  final DateTime createdAt;
}

/// Filter of the shop's orders list.
enum ShopOrdersFilter { active, created, delivered, cancelled, all }

/// Orders on the server (see server/src/orders): the buyer's and the shop's.
class OrdersApi {
  OrdersApi(this._api);

  final ApiClient _api;

  /// [key] is made once per checkout and repeated on retries: the server then makes one order.
  Future<RemoteOrder> place({
    required List<CartLine> lines,
    required String name,
    required String phone,
    required String address,
    required String comment,
    required String key,
  }) async => RemoteOrder.fromJson(
    await _api.postWith(
      '/orders',
      {
        'items': [
          for (final l in lines)
            {'productId': l.product.id, 'qty': l.qty, if (l.color != null) 'color': l.color, if (l.size != null) 'size': l.size},
        ],
        'customerName': name,
        'customerPhone': phone,
        'address': address,
        if (comment.isNotEmpty) 'comment': comment,
      },
      headers: {'Idempotency-Key': key},
    ),
  );

  Future<Paged<RemoteOrderSummary>> mine({int offset = 0}) async => _page(await _api.get('/orders?offset=$offset&limit=20'));

  Future<RemoteOrder> mineOne(String id) async => RemoteOrder.fromJson(await _api.get('/orders/${Uri.encodeComponent(id)}'));

  Future<RemoteOrder> cancel(String id, String reason) async =>
      RemoteOrder.fromJson(await _api.post('/orders/${Uri.encodeComponent(id)}/cancel', {if (reason.isNotEmpty) 'reason': reason}));

  Future<Paged<RemoteOrderSummary>> shopOrders(ShopOrdersFilter filter, {int offset = 0}) async {
    final status = switch (filter) {
      ShopOrdersFilter.active => 'active',
      ShopOrdersFilter.created => 'new',
      ShopOrdersFilter.delivered => 'delivered',
      ShopOrdersFilter.cancelled => 'cancelled',
      ShopOrdersFilter.all => null,
    };
    return _page(await _api.get('/seller/orders?offset=$offset&limit=20${status == null ? '' : '&status=$status'}'));
  }

  Future<RemoteOrder> shopOrder(String id) async => RemoteOrder.fromJson(await _api.get('/seller/orders/${Uri.encodeComponent(id)}'));

  /// The shop moves the order on; a cancel needs a [reason] the buyer will see.
  Future<RemoteOrder> move(String id, OrderStatus to, {String reason = ''}) async => RemoteOrder.fromJson(
    await _api.patch('/seller/orders/${Uri.encodeComponent(id)}', {
      'status': orderStatusToApi(to),
      if (reason.isNotEmpty) 'reason': reason,
    }),
  );

  /// How many orders wait for the shop's answer: the badge and the "new order" notice.
  Future<int> waitingCount() async => ((await _api.get('/seller/orders/summary'))['new'] as num).toInt();

  Paged<RemoteOrderSummary> _page(Map<String, dynamic> res) => Paged(
    [for (final o in res['items'] as List) RemoteOrderSummary.fromJson(o as Map<String, dynamic>)],
    hasMore: res['hasMore'] as bool,
    total: (res['total'] as num?)?.toInt(),
  );
}

/// Keeps the shop's count of new orders fresh: when the app opens, comes back to the screen, and
/// every two minutes while it is on screen (a tiny request). When the count grows, [onNewOrders]
/// lets the app show a notice — the seller learns about a new order without opening the panel.
/// Push notifications come on Day 6.
class SellerOrdersWatch extends ChangeNotifier {
  SellerOrdersWatch(this._api, {this.interval = const Duration(minutes: 2)});

  final OrdersApi _api;
  final Duration interval;
  void Function(int added)? onNewOrders;

  int _waiting = 0;
  bool _known = false;
  Timer? _timer;

  /// Bumped on stop: an answer to a request sent before that is stale (the seller signed out meanwhile).
  int _generation = 0;

  /// Orders waiting for the shop's answer (status "new").
  int get waiting => _waiting;
  bool get running => _timer != null;

  void start() {
    _timer?.cancel();
    _timer = Timer.periodic(interval, (_) => refresh());
    refresh();
  }

  /// The app went to the background: no requests until it comes back.
  void pause() {
    _timer?.cancel();
    _timer = null;
  }

  /// Signed out or not a seller any more.
  void stop() {
    pause();
    _generation++;
    _known = false;
    if (_waiting != 0) {
      _waiting = 0;
      notifyListeners();
    }
  }

  Future<void> refresh() async {
    final generation = _generation;
    try {
      final count = await _api.waitingCount();
      if (generation != _generation) return;
      final grew = _known && count > _waiting;
      final added = count - _waiting;
      _known = true;
      if (count != _waiting) {
        _waiting = count;
        notifyListeners();
      }
      if (grew) onNewOrders?.call(added);
    } catch (_) {
      // No network for a moment: the next check will catch up.
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _generation++;
    super.dispose();
  }
}
