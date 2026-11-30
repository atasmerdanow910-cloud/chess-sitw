import 'package:bazar_tm/core/api/api_client.dart';
import 'package:bazar_tm/core/cache/photo_provider_io.dart';
import 'package:bazar_tm/data/auth_store.dart';
import 'package:bazar_tm/data/catalog.dart';
import 'package:bazar_tm/features/catalog/catalog_screen.dart';
import 'package:bazar_tm/features/home/home_screen.dart';
import 'package:bazar_tm/data/stores.dart';
import 'package:bazar_tm/features/profile/favorites_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_server.dart';
import 'helpers.dart';

const sellerA = '+99365100001';
const sellerB = '+99365100002';
const buyer = '+99365100009';
const password = 'Bazar-2026';

/// Two shops with goods, as the real server would give them. The power bank is sold out and the
/// most viewed; the silk dress is the newest; one product is hidden by its shop.
FakeServer catalogServer() {
  final server = FakeServer()
    ..addUser(sellerA, password, name: 'Seller A', role: 'seller')
    ..addUser(sellerB, password, name: 'Seller B', role: 'seller')
    ..addUser(buyer, password, name: 'Aýna');
  server.shops[sellerA]!['name'] = 'Ak Ýol Trade';
  server.shops[sellerB]!['name'] = 'Merjen Moda';
  server
    ..addProduct(sellerA, 'Redmi Note 14 Pro', price: 4850, stock: 7, photos: 2, views: 50, description: 'Глобальная версия')
    ..addProduct(sellerA, 'Чехол для телефона', price: 99.5, stock: 30, views: 10)
    ..addProduct(sellerA, 'Power bank', price: 390, stock: 0, views: 999)
    ..addProduct(sellerA, 'Скрытый', visible: false)
    ..addProduct(sellerB, 'Ýüpek köýnek', price: 1150, stock: 3, views: 30, categoryId: 'clothes');
  return server;
}

/// The vertical list of a screen (not the category chips or the search field, which scroll sideways).
Finder listOf(Type screen) => find
    .descendant(of: find.byType(screen), matching: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down))
    .first;

/// A fresh app for another account: the previous one is taken down completely first.
Future<void> restartApp(WidgetTester tester, AuthStore auth) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await pumpApp(tester, prefs: {'locale': 'ru'}, auth: auth);
}

/// The query of the last request to [path], decoded.
Map<String, String> lastQuery(FakeServer server, String path) {
  final request = server.queries.lastWhere((q) => q.startsWith('GET $path'));
  return Uri.parse('https://x${request.substring(4)}').queryParameters;
}

void main() {
  group('RemoteCatalog', () {
    late FakeServer server;
    late RemoteCatalog catalog;

    setUp(() {
      server = catalogServer();
      catalog = RemoteCatalog(server.auth().api);
    });

    test('home: categories in both languages, the newest products, shops with goods', () async {
      final home = await catalog.home();
      expect(home.categories.map((c) => c.id), ['clothes', 'phones', 'home']);
      expect(home.categories.first.name(const Locale('tk')), 'Eşikler');
      expect(home.newProducts.first.title, 'Ýüpek köýnek');
      expect(home.newProducts.map((p) => p.title), isNot(contains('Скрытый')));
      expect(home.popularShops.map((s) => s.name), unorderedEquals(['Ak Ýol Trade', 'Merjen Moda']));
    });

    test('products: sends the search, filters and order; prices keep their tenge', () async {
      final page = await catalog.products(
        const ProductQuery(search: ' Чехол ', categoryId: 'phones', priceMin: 99.5, priceMax: 1000, sort: CatalogSort.cheap),
      );
      expect(page.items.single.title, 'Чехол для телефона');
      expect(page.items.single.price, 99.5);
      expect(lastQuery(server, '/catalog/products'), {
        'search': 'Чехол',
        'categoryId': 'phones',
        'priceMin': '99.5',
        'priceMax': '1000',
        'sort': 'cheap',
        'offset': '0',
        'limit': '20',
      });
    });

    test('sold-out goods come last, whatever the order', () async {
      final popular = await catalog.products(const ProductQuery());
      expect(popular.items.last.title, 'Power bank');
      expect(popular.total, 4);
    });

    test('pages: hasMore, the next offset, the total only on the first page', () async {
      final first = await catalog.products(const ProductQuery(limit: 2));
      final second = await catalog.products(const ProductQuery(limit: 2).page(2));
      expect(first.hasMore, isTrue);
      expect(first.total, 4);
      expect(second.total, isNull);
      expect({...first.items.map((p) => p.id), ...second.items.map((p) => p.id)}, hasLength(4));
      expect(lastQuery(server, '/catalog/products')['offset'], '2');
    });

    test('product: the full card with every photo; a removed product is "not found"', () async {
      final tile = (await catalog.products(const ProductQuery(search: 'redmi'))).items.single;
      expect(tile.detailed, isFalse);
      expect(tile.photos, hasLength(1));
      final full = await catalog.product(tile.id);
      expect(full.detailed, isTrue);
      expect(full.photos, hasLength(2));
      expect(full.description, 'Глобальная версия');
      await expectLater(catalog.product('p-missing'), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'not_found')));
    });

    test('the shop phone is only for signed-in users', () async {
      server.shops[sellerA]!['phone'] = '+99365123123';
      final shopId = server.shops[sellerA]!['id'] as String;
      expect((await catalog.shop(shopId)).hasPhone, isTrue);
      await expectLater(catalog.shopPhone(shopId), throwsA(isA<ApiException>()));
      final auth = server.auth();
      await auth.login(phone: buyer, password: password);
      expect(await RemoteCatalog(auth.api).shopPhone(shopId), '+99365123123');
    });

    test('finds Turkmen words typed without Turkmen letters', () async {
      expect((await catalog.products(const ProductQuery(search: 'yupek'))).items.single.title, 'Ýüpek köýnek');
      expect((await catalog.shops(search: 'ak yol')).items.single.name, 'Ak Ýol Trade');
    });
  });

  test('photos are kept under a short, steady, distinct name', () {
    const a = 'https://sstymmarket.click/bazar-media/products/s/1.webp';
    const b = 'https://sstymmarket.click/bazar-media/products/s/1_t.webp';
    expect(PhotoDiskCache.fileName(a), PhotoDiskCache.fileName(a));
    expect(PhotoDiskCache.fileName(a), isNot(PhotoDiskCache.fileName(b)));
    expect(PhotoDiskCache.fileName(a), matches(RegExp(r'^[0-9a-f]{16}\.img$')));
  });

  group('FavoritesStore with a server', () {
    test('a guest is asked to sign in and nothing is sent', () async {
      final server = catalogServer();
      final auth = server.auth();
      final store = FavoritesStore(api: auth.api, signedIn: () => auth.signedIn);
      expect(store.needsSignIn, isTrue);
      expect(await store.toggle('p-1'), isFalse);
      expect(store.contains('p-1'), isFalse);
      expect(server.paths.where((p) => p.contains('/favorites')), isEmpty);
    });

    test('saves on the server, so another phone of the same account sees it', () async {
      final server = catalogServer();
      final redmi = server.products[sellerA]!.firstWhere((p) => p['title'] == 'Redmi Note 14 Pro')['id'] as String;
      final phone1 = server.auth();
      await phone1.login(phone: buyer, password: password);
      final store1 = FavoritesStore(api: phone1.api, signedIn: () => phone1.signedIn);
      expect(await store1.toggle(redmi), isTrue);
      expect(server.paths, contains('PUT /favorites/$redmi'));

      final phone2 = server.auth();
      await phone2.login(phone: buyer, password: password);
      final store2 = FavoritesStore(api: phone2.api, signedIn: () => phone2.signedIn);
      await store2.sync();
      expect(store2.contains(redmi), isTrue);

      await store2.toggle(redmi);
      expect(server.favorites[buyer], isEmpty);
    });

    test('the heart changes back when the server refuses', () async {
      final server = catalogServer();
      final auth = server.auth();
      await auth.login(phone: buyer, password: password);
      final store = FavoritesStore(api: auth.api, signedIn: () => auth.signedIn);
      await expectLater(store.toggle('p-missing'), throwsA(isA<ApiException>()));
      expect(store.contains('p-missing'), isFalse);
    });

    test('the demo keeps favorites on the phone, no account needed', () async {
      final store = FavoritesStore();
      expect(store.needsSignIn, isFalse);
      expect(await store.toggle('p1'), isTrue);
      expect(store.contains('p1'), isTrue);
    });
  });

  group('screens with the server', () {
    testWidgets('home shows the newest products and the shops from the server', (tester) async {
      final server = catalogServer();
      await pumpApp(tester, prefs: {'locale': 'ru'}, auth: server.auth());
      expect(server.paths, contains('GET /catalog/home'));
      expect(find.text('Merjen Moda'), findsWidgets);
      await tester.scrollUntilVisible(find.text('Ýüpek köýnek'), 300, scrollable: listOf(HomeScreen));
      expect(find.text('Ýüpek köýnek'), findsOneWidget);
      expect(find.text('Скрытый'), findsNothing);
    });

    testWidgets('catalog: the search and the filters go to the server; sold-out goods are marked', (tester) async {
      final server = catalogServer();
      await pumpApp(tester, prefs: {'locale': 'ru'}, auth: server.auth());
      await tester.tap(find.text('Каталог'));
      await tester.pumpAndSettle();
      expect(find.text('Найдено 4 товара'), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, 'чехол');
      await tester.pumpAndSettle();
      expect(find.text('Найден 1 товар'), findsOneWidget);
      expect(find.text('Чехол для телефона'), findsOneWidget);
      expect(lastQuery(server, '/catalog/products')['search'], 'чехол');

      await tester.enterText(find.byType(TextField).first, '');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Фильтры'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextFormField, 'Цена от, TMT'), '100');
      await tester.enterText(find.widgetWithText(TextFormField, 'Цена до, TMT'), '5 000');
      await tester.tap(find.text('Сначала дешёвые'));
      await tester.tap(find.text('Применить'));
      await tester.pumpAndSettle();
      expect(lastQuery(server, '/catalog/products'), containsPair('priceMin', '100'));
      expect(lastQuery(server, '/catalog/products'), containsPair('priceMax', '5000'));
      expect(lastQuery(server, '/catalog/products'), containsPair('sort', 'cheap'));
      expect(find.text('Найдено 3 товара'), findsOneWidget);
      // The sold-out power bank (390 TMT) is in range: shown, marked, after the goods in stock.
      await tester.scrollUntilVisible(find.text('Нет в наличии'), 300, scrollable: listOf(CatalogScreen));
      expect(find.text('Нет в наличии'), findsOneWidget);
    });

    testWidgets('catalog loads the next page when the list is scrolled to the end', (tester) async {
      final server = FakeServer()..addUser(sellerA, password, role: 'seller');
      for (var i = 1; i <= 25; i++) {
        server.addProduct(sellerA, 'Товар $i', views: i);
      }
      await pumpApp(tester, prefs: {'locale': 'ru'}, auth: server.auth());
      await tester.tap(find.text('Каталог'));
      await tester.pumpAndSettle();
      expect(find.text('Найдено 25 товаров'), findsOneWidget);
      // The least viewed product is on the second page.
      await tester.scrollUntilVisible(find.text('Товар 1'), 500, scrollable: listOf(CatalogScreen));
      expect(find.text('Товар 1'), findsOneWidget);
      expect(lastQuery(server, '/catalog/products')['offset'], '20');
    });

    testWidgets('the product page loads the full product', (tester) async {
      final server = catalogServer();
      await pumpApp(tester, prefs: {'locale': 'ru'}, auth: server.auth());
      await tester.tap(find.text('Каталог'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Redmi Note 14 Pro'));
      await tester.pumpAndSettle();
      expect(find.text('Глобальная версия'), findsOneWidget);
      expect(server.paths.where((p) => p.startsWith('GET /catalog/products/p-')), hasLength(1));
    });

    testWidgets('a product the shop has hidden says it is no longer sold', (tester) async {
      final server = catalogServer();
      await pumpApp(tester, prefs: {'locale': 'ru'}, auth: server.auth());
      await tester.tap(find.text('Каталог'));
      await tester.pumpAndSettle();
      server.products[sellerA]!.firstWhere((p) => p['title'] == 'Чехол для телефона')['visible'] = false;
      await tester.tap(find.text('Чехол для телефона'));
      await tester.pumpAndSettle();
      expect(find.text('Товар снят с продажи'), findsOneWidget);
    });

    testWidgets('the shop phone: a guest is asked to sign in, a signed-in buyer sees it', (tester) async {
      final server = catalogServer();
      server.shops[sellerA]!['phone'] = '+99365123123';
      Future<void> openShop() async {
        await tester.tap(find.text('Каталог'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Магазины'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Ak Ýol Trade'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Показать телефон'));
        await tester.pumpAndSettle();
      }

      await pumpApp(tester, prefs: {'locale': 'ru'}, auth: server.auth());
      await openShop();
      expect(find.text('Войдите, чтобы увидеть телефон магазина'), findsOneWidget);
      expect(server.paths.where((p) => p.endsWith('/contact')), isEmpty);

      final auth = server.auth();
      await tester.runAsync(() => auth.login(phone: buyer, password: password));
      await restartApp(tester, auth);
      await openShop();
      expect(find.text('Телефон магазина'), findsOneWidget);
      expect(find.text('+993 65 123123'), findsOneWidget);
    });

    testWidgets('favorites: a guest is asked to sign in; a buyer saves on the server', (tester) async {
      final server = catalogServer();
      await pumpApp(tester, prefs: {'locale': 'ru'}, auth: server.auth());
      await tester.tap(find.text('Каталог'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('В избранное').first);
      await tester.pumpAndSettle();
      expect(find.text('Войдите, чтобы сохранять избранное'), findsOneWidget);
      expect(server.paths.where((p) => p.contains('/favorites')), isEmpty);

      final auth = server.auth();
      await tester.runAsync(() => auth.login(phone: buyer, password: password));
      await restartApp(tester, auth);
      await tester.tap(find.text('Каталог'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('В избранное').first);
      await tester.pumpAndSettle();
      expect(server.paths.where((p) => p.startsWith('PUT /favorites/')), hasLength(1));
      expect(find.byTooltip('Убрать из избранного'), findsOneWidget);

      await tester.tap(find.text('Профиль'));
      await tester.pumpAndSettle();
      await tapText(tester, 'Избранное');
      expect(server.paths, contains('GET /favorites'));
      // The most viewed product in stock was the first tile: it is the one saved.
      expect(find.descendant(of: find.byType(FavoritesScreen), matching: find.text('Redmi Note 14 Pro')), findsOneWidget);
    });
  });
}
