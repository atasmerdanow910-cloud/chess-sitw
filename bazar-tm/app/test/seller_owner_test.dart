import 'dart:convert';

import 'package:bazar_tm/core/api/api_client.dart';
import 'package:bazar_tm/data/seller_remote.dart';
import 'package:bazar_tm/features/seller/remote_product_edit_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_server.dart';
import 'helpers.dart';

const sellerPhone = '+99365123456';
const ownerPhone = '+99362000000';
const photo = PickedPhoto(bytes: [0xFF, 0xD8, 0xFF, 0xD9], name: 'photo.jpg');

Future<FakeServer> signedInServer(WidgetTester? tester, {String role = 'seller'}) async {
  final server = FakeServer()
    ..addUser(role == 'owner' ? ownerPhone : sellerPhone, 'Bazar-2026', name: role == 'owner' ? 'Owner' : 'Seller', role: role);
  return server;
}

void main() {
  group('prices', () {
    test('accepts manat with tenge written the usual way', () {
      expect(parsePrice('1250'), 1250);
      expect(parsePrice('1 250'), 1250);
      expect(parsePrice('99,50'), 99.5);
      expect(parsePrice('99.5'), 99.5);
      expect(parsePrice('0'), isNull);
      expect(parsePrice('10,555'), isNull);
      expect(parsePrice('abc'), isNull);
      expect(priceText(1250), '1250');
      expect(priceText(99.5), '99,50');
    });
  });

  group('ApiClient for photos', () {
    test('answers from nginx without JSON become clear codes', () async {
      final tooBig = ApiClient(baseUrl: 'https://x/api/v1', httpClient: MockClient((r) async => http.Response('<html>413</html>', 413)));
      await expectLater(
        tooBig.upload('/p', [1, 2], filename: 'a.jpg'),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'file_too_large')),
      );
      final down = ApiClient(baseUrl: 'https://x/api/v1', httpClient: MockClient((r) async => http.Response('<html>502</html>', 502)));
      await expectLater(down.get('/me'), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'server_unavailable')));
    });

    test('photo paths become full addresses on the API host', () {
      final api = ApiClient(baseUrl: 'https://sstymmarket.click/api/v1');
      expect(api.mediaUrl('/bazar-media/products/s/1.webp'), 'https://sstymmarket.click/bazar-media/products/s/1.webp');
      expect(api.mediaUrl('https://cdn.example.com/a.webp'), 'https://cdn.example.com/a.webp');
    });

    test('an upload is sent again after a token refresh', () async {
      final seen = <String>[];
      final api = ApiClient(
        baseUrl: 'https://x',
        httpClient: MockClient((r) async {
          seen.add('${r.headers['Authorization']} ${r.headers['content-type']?.split(';').first}');
          return r.headers['Authorization'] == 'Bearer new'
              ? http.Response(jsonEncode({'ok': true}), 201)
              : http.Response(jsonEncode({'error': 'session_expired'}), 401);
        }),
      )..accessToken = 'old';
      api.onUnauthorized = () async => api.accessToken = 'new';
      expect((await api.upload('/seller/products/1/photos', [1, 2, 3], filename: 'a.jpg'))['ok'], isTrue);
      expect(seen, ['Bearer old multipart/form-data', 'Bearer new multipart/form-data']);
    });
  });

  group('SellerRemoteStore', () {
    late FakeServer server;
    late SellerRemoteStore store;

    setUp(() async {
      server = FakeServer()..addUser(sellerPhone, 'Bazar-2026', name: 'Seller', role: 'seller');
      server.addProduct(sellerPhone, 'Power bank', photos: 1);
      final auth = server.auth();
      await auth.login(phone: sellerPhone, password: 'Bazar-2026');
      store = SellerRemoteStore(auth.api);
      await store.load();
    });

    test('loads the shop, its products and the categories', () {
      expect(store.shop!.name, startsWith('Ak Ýol Trade'));
      expect(store.products.single.title, 'Power bank');
      expect(store.categories.map((c) => c.id), contains('phones'));
    });

    test('a new product is saved first, then its photos are uploaded', () async {
      final saved = await store.saveProduct(
        input: const ProductInput(title: 'Чехол', description: '', categoryId: 'phones', price: 45.5, stock: 12),
        newPhotos: [photo, photo],
      );
      expect(saved.price, 45.5);
      expect(saved.photos, hasLength(2));
      expect(server.uploads, 2);
      expect(store.products.first.id, saved.id);
    });

    test('main photo, photo removal, hiding and deleting', () async {
      var product = await store.saveProduct(
        input: const ProductInput(title: 'Пальто', description: '', categoryId: 'clothes', price: 1150, stock: 6),
        newPhotos: [photo, photo, photo],
      );
      final last = product.photos.last.id;
      product = await store.makeMainPhoto(product, last);
      expect(product.photos.first.id, last);
      product = await store.deletePhoto(product.id, last);
      expect(product.photos.map((p) => p.id), isNot(contains(last)));
      product = await store.setVisible(product, false);
      expect(product.visible, isFalse);
      await store.deleteProduct(product);
      expect(store.products.any((p) => p.id == product.id), isFalse);
    });

    test('logo upload updates the shop', () async {
      await store.uploadLogo(photo);
      expect(store.shop!.logoUrl, startsWith('/bazar-media/logos/'));
    });
  });

  group('screens', () {
    testWidgets('a seller adds a product with a price in tenge and sees it in the list', (tester) async {
      final server = FakeServer()..addUser(sellerPhone, 'Bazar-2026', name: 'Seller', role: 'seller');
      server.addProduct(sellerPhone, 'Power bank', photos: 1);
      final auth = server.auth();
      await tester.runAsync(() => auth.login(phone: sellerPhone, password: 'Bazar-2026'));
      await pumpApp(tester, prefs: {'locale': 'ru'}, auth: auth);

      await tester.tap(find.text('Профиль'));
      await tester.pumpAndSettle();
      await tapText(tester, 'Панель торговца');
      // Day 8 put the shop's figures above it: scroll down to the products that need attention.
      await tester.scrollUntilVisible(
        find.text('Требуют внимания'),
        300,
        scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).last,
      );
      expect(find.text('Требуют внимания'), findsOneWidget);
      await tester.tap(panelTab('Товары'));
      await tester.pumpAndSettle();
      expect(find.text('Power bank'), findsOneWidget);

      await tapText(tester, 'Добавить товар');
      await tester.tap(find.text('Сохранить'));
      await tester.pumpAndSettle();
      expect(find.text('Введите цену, например 1250 или 99,50'), findsOneWidget);

      await tester.enterText(find.widgetWithText(TextFormField, 'Название'), 'Чехол для телефона');
      await tester.enterText(find.widgetWithText(TextFormField, 'Цена, TMT'), '99,50');
      await tester.enterText(find.widgetWithText(TextFormField, 'Остаток, шт.'), '12');
      await tester.ensureVisible(find.byType(DropdownButtonFormField<String>));
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Телефоны').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Сохранить'));
      await tester.pumpAndSettle();

      expect(find.text('Чехол для телефона'), findsOneWidget);
      expect(find.text('99,50 TMT'), findsOneWidget);
      expect(server.paths, contains('POST /seller/products'));
    });

    testWidgets('a seller edits the shop profile', (tester) async {
      final server = FakeServer()..addUser(sellerPhone, 'Bazar-2026', name: 'Seller', role: 'seller');
      final auth = server.auth();
      await tester.runAsync(() => auth.login(phone: sellerPhone, password: 'Bazar-2026'));
      await pumpApp(tester, prefs: {'locale': 'ru'}, auth: auth);
      await tester.tap(find.text('Профиль'));
      await tester.pumpAndSettle();
      await tapText(tester, 'Панель торговца');
      // The last tab may be scrolled out of view on a narrow phone.
      await tester.ensureVisible(panelTab('Магазин'));
      await tester.pumpAndSettle();
      await tester.tap(panelTab('Магазин'));
      await tester.pumpAndSettle();

      await tester.enterText(find.widgetWithText(TextFormField, 'Название магазина'), 'Merdan Telefon');
      // The form is long: scroll down to the working hours.
      final hours = find.widgetWithText(TextFormField, 'Часы работы');
      await tester.scrollUntilVisible(
        hours,
        200,
        scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).last,
      );
      await tester.enterText(hours, '09:00–19:00');
      await tapText(tester, 'Сохранить');
      expect(find.text('Сохранено'), findsOneWidget);
      expect(server.shops[sellerPhone]!['name'], 'Merdan Telefon');
      expect(server.shops[sellerPhone]!['hours'], '09:00–19:00');
      expect(find.text('Merdan Telefon'), findsWidgets);
    });

    testWidgets('the owner creates a seller code and can revoke it', (tester) async {
      final server = FakeServer()..addUser(ownerPhone, 'Bazar-2026', name: 'Owner', role: 'owner');
      final auth = server.auth();
      await tester.runAsync(() => auth.login(phone: ownerPhone, password: 'Bazar-2026'));
      await pumpApp(tester, prefs: {'locale': 'ru'}, auth: auth);
      await tester.tap(find.text('Профиль'));
      await tester.pumpAndSettle();
      await tapText(tester, 'Пригласить торговца');
      expect(find.text('Приглашений пока нет'), findsOneWidget);

      await tester.enterText(find.widgetWithText(TextFormField, 'Имя торговца'), 'Merdan');
      await tester.enterText(find.widgetWithText(TextFormField, 'Название магазина'), 'Merdan Telefon');
      await tapText(tester, 'Создать код');
      expect(find.textContaining('ABCD-EFGH-'), findsOneWidget);
      await tester.tap(find.text('Продолжить'));
      await tester.pumpAndSettle();

      expect(find.text('Merdan Telefon'), findsOneWidget);
      expect(find.text('Действует'), findsOneWidget);
      await tester.tap(find.byTooltip('Отменить код'));
      await tester.pumpAndSettle();
      expect(find.text('Отменён'), findsOneWidget);
    });
  });
}
