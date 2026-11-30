import 'package:material_ui/material_ui.dart';

import '../core/api/api_client.dart';
import 'owner_remote.dart';

export 'owner_remote.dart' show PlanInfo, SubscriptionInfo, SubscriptionState;

/// Category as the server sends it, with both names.
class CategoryInfo {
  const CategoryInfo({required this.id, required this.nameRu, required this.nameTk, required this.icon});

  factory CategoryInfo.fromJson(Map<String, dynamic> j) =>
      CategoryInfo(id: j['id'] as String, nameRu: j['nameRu'] as String, nameTk: j['nameTk'] as String, icon: j['icon'] as String);

  final String id;
  final String nameRu;
  final String nameTk;
  final String icon;

  String name(Locale locale) => locale.languageCode == 'tk' ? nameTk : nameRu;
}

class RemotePhoto {
  const RemotePhoto({required this.id, required this.url, required this.thumbUrl});

  factory RemotePhoto.fromJson(Map<String, dynamic> j) =>
      RemotePhoto(id: j['id'] as String, url: j['url'] as String, thumbUrl: j['thumbUrl'] as String);

  final String id;

  /// Paths on the server (/bazar-media/…); [ApiClient.mediaUrl] turns them into full addresses.
  final String url;
  final String thumbUrl;
}

/// A product of the seller's own shop, as stored on the server.
class RemoteProduct {
  const RemoteProduct({
    required this.id,
    required this.title,
    required this.description,
    required this.categoryId,
    required this.price,
    required this.stock,
    required this.visible,
    this.colors = const [],
    this.sizes = const [],
    this.photos = const [],
    this.views = 0,
    this.moderationReason,
  });

  factory RemoteProduct.fromJson(Map<String, dynamic> j) => RemoteProduct(
    id: j['id'] as String,
    title: j['title'] as String,
    description: (j['description'] as String?) ?? '',
    categoryId: j['categoryId'] as String,
    price: (j['price'] as num).toDouble(),
    stock: (j['stock'] as num).toInt(),
    visible: j['visible'] as bool,
    colors: (j['colors'] as List? ?? const []).cast<String>(),
    sizes: (j['sizes'] as List? ?? const []).cast<String>(),
    photos: (j['photos'] as List? ?? const []).map((p) => RemotePhoto.fromJson(p as Map<String, dynamic>)).toList(),
    views: (j['views'] as num?)?.toInt() ?? 0,
    moderationReason: (j['moderation'] as Map<String, dynamic>?)?['reason'] as String?,
  );

  final String id;
  final String title;
  final String description;
  final String categoryId;

  /// Manat; may have tenge (2 decimals).
  final double price;
  final int stock;
  final bool visible;
  final List<String> colors;
  final List<String> sizes;
  final List<RemotePhoto> photos;
  final int views;

  /// Set when the platform owner hid the product after a complaint: the reason, shown to the
  /// seller. Buyers don't see the product, and the seller can't show it again.
  final String? moderationReason;

  bool get moderated => moderationReason != null;
}

/// The seller's shop profile on the server.
class ShopProfile {
  const ShopProfile({
    required this.id,
    required this.name,
    required this.status,
    this.subscriptionUntil,
    this.description = '',
    this.address = '',
    this.phone = '',
    this.hours = '',
    this.legalName = '',
    this.returnPolicy = '',
    this.logoUrl,
    this.productCount = 0,
    this.plan,
    this.subscription,
    this.code,
    this.verified = false,
    this.rating,
    this.ratingCount = 0,
  });

  factory ShopProfile.fromJson(Map<String, dynamic> j) => ShopProfile(
    id: j['id'] as String,
    name: j['name'] as String,
    status: j['status'] as String,
    subscriptionUntil: j['subscriptionUntil'] == null ? null : DateTime.parse(j['subscriptionUntil'] as String).toLocal(),
    description: (j['description'] as String?) ?? '',
    address: (j['address'] as String?) ?? '',
    phone: (j['phone'] as String?) ?? '',
    hours: (j['hours'] as String?) ?? '',
    legalName: (j['legalName'] as String?) ?? '',
    returnPolicy: (j['returnPolicy'] as String?) ?? '',
    logoUrl: j['logoUrl'] as String?,
    productCount: (j['productCount'] as num?)?.toInt() ?? 0,
    plan: j['plan'] == null ? null : PlanInfo.fromJson(j['plan'] as Map<String, dynamic>),
    subscription: j['subscription'] == null ? null : SubscriptionInfo.fromJson(j['subscription'] as Map<String, dynamic>),
    code: j['code'] as String?,
    verified: j['verified'] as bool? ?? false,
    rating: ((j['rating'] as Map<String, dynamic>?)?['average'] as num?)?.toDouble(),
    ratingCount: ((j['rating'] as Map<String, dynamic>?)?['count'] as num?)?.toInt() ?? 0,
  );

  final String id;
  final String name;
  final String status;
  final DateTime? subscriptionUntil;
  final String description;
  final String address;
  final String phone;
  final String hours;
  final String legalName;
  final String returnPolicy;
  final String? logoUrl;
  final int productCount;

  /// The tariff and its product limit (null limit: no limit).
  final PlanInfo? plan;

  /// Paid, ending soon, in the grace days, hidden, blocked: shown on top of the seller panel.
  final SubscriptionInfo? subscription;

  /// The shop's link and QR code: /s/<code> on the site.
  final String? code;
  final bool verified;
  final double? rating;
  final int ratingCount;

  /// No room for one more product on this plan.
  bool get atLimit => plan?.productLimit != null && productCount >= plan!.productLimit!;
}

/// A product in the seller's "most viewed" or "most ordered" list.
@immutable
class TopProduct {
  const TopProduct({required this.id, required this.title, this.photoUrl, required this.value});

  factory TopProduct.fromJson(Map<String, dynamic> j) => TopProduct(
    id: j['id'] as String,
    title: j['title'] as String,
    photoUrl: j['photoUrl'] as String?,
    value: (j['value'] as num).toInt(),
  );

  final String id;
  final String title;
  final String? photoUrl;

  /// Views, or pieces ordered.
  final int value;
}

/// The seller's figures (spec, section 4: views, orders, popular products).
@immutable
class SellerStats {
  const SellerStats(this.json);

  final Map<String, dynamic> json;

  int _of(String group, String key) => ((json[group] as Map<String, dynamic>)[key] as num? ?? 0).toInt();

  int get views => (json['views'] as num? ?? 0).toInt();
  int get ordersTotal => _of('orders', 'total');
  int get ordersNew => _of('orders', 'new');
  int get ordersInWork => _of('orders', 'confirmed') + _of('orders', 'shipping');
  int get ordersDelivered => _of('orders', 'delivered');
  int get ordersCancelled => _of('orders', 'cancelled');
  double get revenueMonth => ((json['revenue'] as Map<String, dynamic>)['month'] as num? ?? 0).toDouble();
  double? get rating => ((json['rating'] as Map<String, dynamic>)['average'] as num?)?.toDouble();
  int get ratingCount => _of('rating', 'count');

  List<DayFigure> get ordersByDay => [
    for (final d in json['ordersByDay'] as List)
      DayFigure(
        DateTime.parse((d as Map<String, dynamic>)['day'] as String),
        (d['orders'] as num).toInt(),
        (d['amount'] as num).toDouble(),
      ),
  ];

  List<TopProduct> get topViewed => [for (final p in json['topViewed'] as List) TopProduct.fromJson(p as Map<String, dynamic>)];
  List<TopProduct> get topOrdered => [for (final p in json['topOrdered'] as List) TopProduct.fromJson(p as Map<String, dynamic>)];
}

/// What the product form sends. Only the seller's own shop is ever touched: the server takes
/// the shop from the signed-in account, never from this data.
class ProductInput {
  const ProductInput({
    required this.title,
    required this.description,
    required this.categoryId,
    required this.price,
    required this.stock,
    this.colors = const [],
    this.sizes = const [],
  });

  final String title;
  final String description;
  final String categoryId;
  final double price;
  final int stock;
  final List<String> colors;
  final List<String> sizes;

  Map<String, dynamic> toJson() => {
    'title': title,
    'description': description,
    'categoryId': categoryId,
    'price': price,
    'stock': stock,
    'colors': colors,
    'sizes': sizes,
  };
}

/// A photo picked on the phone, already shrunk by the picker.
class PickedPhoto {
  const PickedPhoto({required this.bytes, required this.name});

  final List<int> bytes;
  final String name;

  String get contentType => name.toLowerCase().endsWith('.png')
      ? 'image/png'
      : name.toLowerCase().endsWith('.webp')
      ? 'image/webp'
      : 'image/jpeg';
}

/// The seller panel's data on the server: shop, products, photos, categories.
class SellerRemoteStore extends ChangeNotifier {
  SellerRemoteStore(this.api);

  final ApiClient api;

  ShopProfile? shop;
  List<RemoteProduct> products = const [];
  List<CategoryInfo> categories = const [];
  bool loading = false;
  Object? error;

  bool get loaded => shop != null;

  Future<void> load() async {
    loading = true;
    error = null;
    notifyListeners();
    try {
      final results = await Future.wait([api.get('/seller/shop'), api.get('/seller/products?limit=100'), api.get('/categories')]);
      shop = ShopProfile.fromJson(results[0]);
      products = _products(results[1]);
      categories = (results[2]['items'] as List).map((c) => CategoryInfo.fromJson(c as Map<String, dynamic>)).toList();
    } catch (e) {
      error = e;
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  /// Creates or updates a product, then uploads photos picked before the first save.
  Future<RemoteProduct> saveProduct({String? id, required ProductInput input, List<PickedPhoto> newPhotos = const []}) async {
    var product = RemoteProduct.fromJson(
      id == null ? await api.post('/seller/products', input.toJson()) : await api.patch('/seller/products/$id', input.toJson()),
    );
    _put(product);
    for (final photo in newPhotos) {
      product = await uploadPhoto(product.id, photo);
    }
    await _refreshShop();
    return product;
  }

  Future<RemoteProduct> setVisible(RemoteProduct p, bool visible) async {
    final updated = RemoteProduct.fromJson(await api.patch('/seller/products/${p.id}', {'visible': visible}));
    _put(updated);
    return updated;
  }

  Future<void> deleteProduct(RemoteProduct p) async {
    await api.delete('/seller/products/${p.id}');
    products = products.where((x) => x.id != p.id).toList();
    notifyListeners();
    await _refreshShop();
  }

  Future<RemoteProduct> uploadPhoto(String productId, PickedPhoto photo) async {
    final updated = RemoteProduct.fromJson(
      await api.upload('/seller/products/$productId/photos', photo.bytes, filename: photo.name, contentType: photo.contentType),
    );
    _put(updated);
    return updated;
  }

  Future<RemoteProduct> deletePhoto(String productId, String photoId) async {
    final updated = RemoteProduct.fromJson(await api.delete('/seller/products/$productId/photos/$photoId'));
    _put(updated);
    return updated;
  }

  /// The first photo is the one buyers see in the catalog.
  Future<RemoteProduct> makeMainPhoto(RemoteProduct p, String photoId) async {
    final ids = [photoId, ...p.photos.map((x) => x.id).where((x) => x != photoId)];
    final updated = RemoteProduct.fromJson(await api.put('/seller/products/${p.id}/photos/order', {'ids': ids}));
    _put(updated);
    return updated;
  }

  Future<void> saveShop(Map<String, String> fields) async {
    shop = ShopProfile.fromJson(await api.patch('/seller/shop', fields));
    notifyListeners();
  }

  Future<void> uploadLogo(PickedPhoto photo) async {
    shop = ShopProfile.fromJson(await api.upload('/seller/shop/logo', photo.bytes, filename: photo.name, contentType: photo.contentType));
    notifyListeners();
  }

  /// Views, orders by day and status, money of handed-over orders, popular products, rating.
  Future<SellerStats> stats() async => SellerStats(await api.get('/seller/stats'));

  /// Tariffs with their prices, to show the seller what to pay for.
  Future<List<PlanInfo>> plans() async => [
    for (final p in (await api.get('/seller/plans'))['items'] as List) PlanInfo.fromJson(p as Map<String, dynamic>),
  ];

  /// Forgets everything when the seller signs out.
  void clear() {
    shop = null;
    products = const [];
    error = null;
    notifyListeners();
  }

  Future<void> _refreshShop() async {
    try {
      shop = ShopProfile.fromJson(await api.get('/seller/shop'));
      notifyListeners();
    } on ApiException {
      // The counter can wait for the next screen refresh.
    }
  }

  void _put(RemoteProduct product) {
    final i = products.indexWhere((x) => x.id == product.id);
    products = [...products];
    if (i < 0) {
      products.insert(0, product);
    } else {
      products[i] = product;
    }
    notifyListeners();
  }

  static List<RemoteProduct> _products(Map<String, dynamic> json) =>
      (json['items'] as List).map((p) => RemoteProduct.fromJson(p as Map<String, dynamic>)).toList();
}
