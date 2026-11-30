import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../core/api/api_client.dart';
import 'directory.dart';
import 'mock_data.dart';
import 'models.dart';
import 'stores.dart';

/// Product order in lists. In-stock goods always come first (decision of Day 4).
enum CatalogSort { popular, newest, cheap, expensive }

/// What a product list asks for: text, category, shop, price in manat, order and the page.
@immutable
class ProductQuery {
  const ProductQuery({
    this.search = '',
    this.categoryId,
    this.shopId,
    this.priceMin,
    this.priceMax,
    this.sort = CatalogSort.popular,
    this.offset = 0,
    this.limit = 20,
  });

  final String search;
  final String? categoryId;
  final String? shopId;
  final num? priceMin;
  final num? priceMax;
  final CatalogSort sort;
  final int offset;
  final int limit;

  ProductQuery page(int offset) => ProductQuery(
    search: search,
    categoryId: categoryId,
    shopId: shopId,
    priceMin: priceMin,
    priceMax: priceMax,
    sort: sort,
    offset: offset,
    limit: limit,
  );

  bool get hasPrice => priceMin != null || priceMax != null;
}

/// One page of a list. [total] comes with the first page only.
@immutable
class Paged<T> {
  const Paged(this.items, {required this.hasMore, this.total});

  final List<T> items;
  final bool hasMore;
  final int? total;
}

/// A banner the platform owner put on the home screen: a 2:1 picture, maybe leading to a shop or a category.
@immutable
class HomeBanner {
  const HomeBanner({required this.id, required this.imageUrl, required this.title, this.shopId, this.categoryId});

  factory HomeBanner.fromJson(Map<String, dynamic> j) => HomeBanner(
    id: j['id'] as String,
    imageUrl: j['imageUrl'] as String,
    title: j['title'] as String? ?? '',
    shopId: j['linkType'] == 'shop' ? j['linkId'] as String? : null,
    categoryId: j['linkType'] == 'category' ? j['linkId'] as String? : null,
  );

  final String id;

  /// Server path (/bazar-media/banners/…).
  final String imageUrl;
  final String title;
  final String? shopId;
  final String? categoryId;
}

@immutable
class HomeData {
  const HomeData({this.banners = const [], required this.categories, required this.newProducts, required this.popularShops});

  /// The owner's banners; empty in the demo and until the owner adds some.
  final List<HomeBanner> banners;
  final List<Category> categories;
  final List<Product> newProducts;
  final List<Shop> popularShops;
}

/// Where the buyer's catalog comes from: the server, or demo data when the app has no server.
/// Screens use only this interface, so they work the same way in both.
abstract class CatalogSource {
  /// True when the data comes from the server (photos, sign-in for the phone and favorites).
  bool get remote;

  /// Fires when products change on this phone (the demo seller's edits): lists reload.
  Listenable? get changes;

  Future<HomeData> home();
  Future<Paged<Product>> products(ProductQuery query);

  /// The full product: every photo, the description, colours and sizes.
  Future<Product> product(String id);
  Future<Paged<Shop>> shops({String search = '', int offset = 0, int limit = 20});
  Future<Shop> shop(String id);

  /// The shop of a link or QR code (`https://<site>/s/<code>`).
  Future<Shop> shopByCode(String code);

  /// The shop's phone (signed-in users only on the server), or null when the shop has none.
  Future<String?> shopPhone(String id);

  /// Saved products: on the server for the signed-in user, or the demo ones with these [ids].
  Future<List<Product>> savedProducts(Set<String> ids);
}

/// Lower-case text without Turkmen accents and "ё": "ayakgap" finds "Aýakgap", like on the server.
String foldForSearch(String text) {
  const from = 'äçňöşüýžё';
  const to = 'acnosuyzе';
  final lower = text.toLowerCase();
  final out = StringBuffer();
  for (final ch in lower.split('')) {
    final i = from.indexOf(ch);
    out.write(i < 0 ? ch : to[i]);
  }
  return out.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}

int _byStockThen(Product a, Product b, int Function(Product, Product) then) {
  final stock = (a.stock == 0 ? 1 : 0).compareTo(b.stock == 0 ? 1 : 0);
  return stock != 0 ? stock : then(a, b);
}

Paged<T> _slice<T>(List<T> all, int offset, int limit) {
  final end = min(offset + limit, all.length);
  final items = offset >= all.length ? <T>[] : all.sublist(offset, end);
  return Paged(items, hasMore: end < all.length, total: offset == 0 ? all.length : null);
}

/// The demo build: shops and products on the phone, the same rules as the server.
class DemoCatalog implements CatalogSource {
  DemoCatalog(this._products);

  final ProductStore _products;

  @override
  bool get remote => false;

  @override
  Listenable get changes => _products;

  @override
  Future<HomeData> home() async => HomeData(
    categories: MockData.categories,
    newProducts: _products.visible.where((p) => p.isNew).toList(),
    popularShops: MockData.shops,
  );

  @override
  Future<Paged<Product>> products(ProductQuery q) async {
    final text = foldForSearch(q.search);
    final list = _products.visible.where((p) {
      if (q.categoryId != null && p.categoryId != q.categoryId) return false;
      if (q.shopId != null && p.shopId != q.shopId) return false;
      if (q.priceMin != null && p.price < q.priceMin!) return false;
      if (q.priceMax != null && p.price > q.priceMax!) return false;
      if (text.isEmpty) return true;
      final shop = Directory.shop(p.shopId);
      final cat = Directory.category(p.categoryId);
      return [p.title, shop.name, cat.nameRu, cat.nameTk].any((s) => foldForSearch(s).contains(text));
    }).toList();
    final order = switch (q.sort) {
      CatalogSort.popular => (Product a, Product b) => b.views.compareTo(a.views),
      CatalogSort.newest => (Product a, Product b) => (b.isNew ? 1 : 0).compareTo(a.isNew ? 1 : 0),
      CatalogSort.cheap => (Product a, Product b) => a.price.compareTo(b.price),
      CatalogSort.expensive => (Product a, Product b) => b.price.compareTo(a.price),
    };
    list.sort((a, b) => _byStockThen(a, b, order));
    return _slice(list, q.offset, q.limit);
  }

  @override
  Future<Product> product(String id) async => _products.visible.firstWhere((p) => p.id == id, orElse: () => MockData.product(id));

  @override
  Future<Paged<Shop>> shops({String search = '', int offset = 0, int limit = 20}) async {
    final text = foldForSearch(search);
    final list = text.isEmpty
        ? MockData.shops
        : MockData.shops
              .where((s) => [s.name, s.descriptionRu, s.descriptionTk, s.market].any((x) => foldForSearch(x).contains(text)))
              .toList();
    return _slice(list, offset, limit);
  }

  @override
  Future<Shop> shop(String id) async => Directory.shop(id);

  @override
  Future<Shop> shopByCode(String code) async => throw const ApiException('not_found', status: 404);

  @override
  Future<String?> shopPhone(String id) async => null;

  @override
  Future<List<Product>> savedProducts(Set<String> ids) async => _products.visible.where((p) => ids.contains(p.id)).toList();
}

/// The real catalog from the server (see server/src/catalog).
class RemoteCatalog implements CatalogSource {
  RemoteCatalog(this._api);

  final ApiClient _api;

  @override
  bool get remote => true;

  @override
  Listenable? get changes => null;

  @override
  Future<HomeData> home() async {
    final res = await _api.get('/catalog/home');
    final categories = [for (final c in res['categories'] as List) _category(c as Map<String, dynamic>)];
    Directory.putCategories(categories);
    return HomeData(
      banners: [for (final b in res['banners'] as List? ?? const []) HomeBanner.fromJson(b as Map<String, dynamic>)],
      categories: categories,
      newProducts: [for (final p in res['newProducts'] as List) _card(p as Map<String, dynamic>)],
      popularShops: [for (final s in res['popularShops'] as List) _shop(s as Map<String, dynamic>)],
    );
  }

  @override
  Future<Paged<Product>> products(ProductQuery q) async {
    final res = await _api.get(
      '/catalog/products?${_query({'search': q.search.trim(), 'categoryId': q.categoryId, 'shopId': q.shopId, 'priceMin': _money(q.priceMin), 'priceMax': _money(q.priceMax), 'sort': switch (q.sort) {
        CatalogSort.popular => 'popular',
        CatalogSort.newest => 'new',
        CatalogSort.cheap => 'cheap',
        CatalogSort.expensive => 'expensive',
      }, 'offset': q.offset, 'limit': q.limit})}',
    );
    return Paged(
      [for (final p in res['items'] as List) _card(p as Map<String, dynamic>)],
      hasMore: res['hasMore'] as bool,
      total: (res['total'] as num?)?.toInt(),
    );
  }

  @override
  Future<Product> product(String id) async {
    final j = await _api.get('/catalog/products/${Uri.encodeComponent(id)}');
    final shop = j['shop'] as Map<String, dynamic>;
    final known = Directory.shop(shop['id'] as String);
    Directory.putShop(
      _shop({
        ...shop,
        'hasPhone': known.hasPhone,
        'productCount': known.productCount,
        'description': known.descriptionRu,
        'legalName': known.legalName,
        'returnPolicy': known.returnPolicy,
      }),
    );
    return Product(
      id: j['id'] as String,
      shopId: shop['id'] as String,
      categoryId: j['categoryId'] as String,
      title: j['title'] as String,
      description: j['description'] as String? ?? '',
      price: j['price'] as num,
      stock: (j['stock'] as num).toInt(),
      colors: (j['colors'] as List).cast<String>(),
      sizes: (j['sizes'] as List).cast<String>(),
      views: (j['views'] as num?)?.toInt() ?? 0,
      isNew: _isNew(j['createdAt']),
      photos: [for (final ph in j['photos'] as List) _photo(ph as Map<String, dynamic>)],
      rating: _average(j['rating']),
      ratingCount: _count(j['rating']),
    );
  }

  @override
  Future<Paged<Shop>> shops({String search = '', int offset = 0, int limit = 20}) async {
    final res = await _api.get('/catalog/shops?${_query({'search': search.trim(), 'offset': offset, 'limit': limit})}');
    return Paged(
      [for (final s in res['items'] as List) _shop(s as Map<String, dynamic>)],
      hasMore: res['hasMore'] as bool,
      total: (res['total'] as num?)?.toInt(),
    );
  }

  @override
  Future<Shop> shop(String id) async => _shop(await _api.get('/catalog/shops/${Uri.encodeComponent(id)}'));

  @override
  Future<Shop> shopByCode(String code) async => _shop(await _api.get('/catalog/shops/by-code/${Uri.encodeComponent(code)}'));

  @override
  Future<String?> shopPhone(String id) async => (await _api.get('/catalog/shops/${Uri.encodeComponent(id)}/contact'))['phone'] as String?;

  @override
  Future<List<Product>> savedProducts(Set<String> ids) async {
    final res = await _api.get('/favorites');
    return [for (final p in res['items'] as List) _card(p as Map<String, dynamic>)];
  }

  /// A list tile: one small photo, no description; the shop is remembered by id for other screens.
  Product _card(Map<String, dynamic> j) {
    final shop = j['shop'] as Map<String, dynamic>;
    Directory.putShopIfAbsent(_shop(shop));
    final photo = j['photo'] as Map<String, dynamic>?;
    return Product(
      id: j['id'] as String,
      shopId: shop['id'] as String,
      categoryId: j['categoryId'] as String,
      title: j['title'] as String,
      description: '',
      price: j['price'] as num,
      stock: (j['stock'] as num).toInt(),
      views: (j['views'] as num?)?.toInt() ?? 0,
      isNew: _isNew(j['createdAt']),
      photos: photo == null ? const [] : [_photo(photo)],
      detailed: false,
      rating: _average(j['rating']),
      ratingCount: _count(j['rating']),
    );
  }

  Shop _shop(Map<String, dynamic> j) {
    final id = j['id'] as String;
    final description = j['description'] as String? ?? '';
    final full = Shop(
      id: id,
      name: j['name'] as String,
      descriptionRu: description,
      descriptionTk: description,
      market: j['address'] as String? ?? '',
      hours: j['hours'] as String? ?? '',
      rating: _average(j['rating']) ?? 0,
      reviews: _count(j['rating']),
      verified: j['verified'] as bool? ?? false,
      color: Directory.colorFor(id),
      logoUrl: j['logoUrl'] as String?,
      hasPhone: j['hasPhone'] as bool? ?? false,
      legalName: j['legalName'] as String? ?? '',
      returnPolicy: j['returnPolicy'] as String? ?? '',
      productCount: (j['productCount'] as num?)?.toInt(),
      code: j['code'] as String?,
    );
    if (j.containsKey('hasPhone') || j.containsKey('productCount')) Directory.putShop(full);
    return full;
  }

  static Category _category(Map<String, dynamic> j) {
    final id = j['id'] as String;
    final demo = MockData.categories.where((c) => c.id == id).firstOrNull;
    return Category(
      id: id,
      nameRu: j['nameRu'] as String,
      nameTk: j['nameTk'] as String,
      icon: _icons[j['icon']] ?? demo?.icon ?? Icons.category_rounded,
      color: demo?.color ?? Directory.colorFor(id),
    );
  }

  static ProductPhoto _photo(Map<String, dynamic> j) => ProductPhoto(
    url: j['url'] as String,
    thumbUrl: j['thumbUrl'] as String,
    width: (j['width'] as num?)?.toInt() ?? 0,
    height: (j['height'] as num?)?.toInt() ?? 0,
  );

  static double? _average(Object? rating) => ((rating as Map<String, dynamic>?)?['average'] as num?)?.toDouble();
  static int _count(Object? rating) => ((rating as Map<String, dynamic>?)?['count'] as num?)?.toInt() ?? 0;

  /// "New" for two weeks after the product appears.
  static bool _isNew(Object? createdAt) {
    final at = createdAt is String ? DateTime.tryParse(createdAt) : null;
    return at != null && DateTime.now().difference(at).inDays < 14;
  }

  /// Manat with at most two decimals, as the server expects: "100", "99.5".
  static String? _money(num? value) {
    if (value == null) return null;
    final tenge = (value * 100).round();
    if (tenge % 100 == 0) return '${tenge ~/ 100}';
    return (tenge / 100).toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '');
  }

  static String _query(Map<String, Object?> params) => Uri(
    queryParameters: {
      for (final e in params.entries)
        if (e.value != null && '${e.value}'.isNotEmpty) e.key: '${e.value}',
    },
  ).query;

  static const _icons = categoryIcons;
}

/// Material icon names the server allows for categories (the owner picks one of them).
const categoryIcons = <String, IconData>{
  'checkroom': Icons.checkroom_rounded,
  'directions_walk': Icons.directions_walk_rounded,
  'smartphone': Icons.smartphone_rounded,
  'headphones': Icons.headphones_rounded,
  'chair': Icons.chair_rounded,
  'toys': Icons.toys_rounded,
  'spa': Icons.spa_rounded,
  'watch': Icons.watch_rounded,
  'category': Icons.category_rounded,
  'sports_soccer': Icons.sports_soccer_rounded,
  'menu_book': Icons.menu_book_rounded,
  'kitchen': Icons.kitchen_rounded,
  'local_grocery_store': Icons.local_grocery_store_rounded,
  'pets': Icons.pets_rounded,
  'directions_car': Icons.directions_car_rounded,
  'build': Icons.build_rounded,
  'diamond': Icons.diamond_rounded,
  'local_florist': Icons.local_florist_rounded,
  'computer': Icons.computer_rounded,
  'tv': Icons.tv_rounded,
};
