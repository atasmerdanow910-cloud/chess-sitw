import 'package:bazar_tm/app_scope.dart';
import 'package:bazar_tm/data/catalog.dart';
import 'package:bazar_tm/data/directory.dart';
import 'package:bazar_tm/data/models.dart';
import 'package:bazar_tm/data/orders_remote.dart';
import 'package:bazar_tm/data/stores.dart';
import 'package:bazar_tm/features/shell/root_shell.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_server.dart';
import 'helpers.dart';

const seller = '+99365100001';
const buyer = '+99365100009';
const password = 'Bazar-2026';

/// One shop with a phone in stock (3 pieces) and a cover, and a buyer.
FakeServer ordersServer() {
  final server = FakeServer()
    ..addUser(seller, password, name: 'Merdan', role: 'seller')
    ..addUser(buyer, password, name: 'Aýna');
  server.shops[seller]!['name'] = 'Ak Ýol Trade';
  server
    ..addProduct(seller, 'Redmi Note 14', price: 4850, stock: 3)
    ..addProduct(seller, 'Чехол', price: 99.5, stock: 10);
  return server;
}

/// A product as the catalog gives it, by title.
Future<Product> catalogProduct(FakeServer server, String title) async =>
    (await RemoteCatalog(server.auth().api).products(ProductQuery(search: title))).items.single;

/// A signed-in API client for direct calls.
Future<OrdersApi> ordersApiOf(FakeServer server, String phone) async {
  final auth = server.auth();
  await auth.login(phone: phone, password: password);
  return OrdersApi(auth.api);
}

AppScope appOf(WidgetTester tester) => AppScope.of(tester.element(find.byType(RootShell)));

Future<void> fillCheckout(WidgetTester tester) async {
  await tester.enterText(find.widgetWithText(TextFormField, 'Адрес доставки'), 'Aşgabat, Bitarap Türkmenistan şaýoly 12');
  await tester.pumpAndSettle();
}

void main() {
  group('cart kept on the phone', () {
    test('survives a restart with lines, quantities and the shop name', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final product = Product(
        id: 'real-1',
        shopId: 'shop-real',
        categoryId: 'phones',
        title: 'Redmi',
        description: '',
        price: 99.5,
        stock: 5,
        colors: const ['Синий'],
        photos: const [ProductPhoto(url: '/bazar-media/a.webp', thumbUrl: '/bazar-media/a_t.webp')],
      );
      Directory.putShop(
        Shop(
          id: 'shop-real',
          name: 'Ak Ýol Trade',
          descriptionRu: '',
          descriptionTk: '',
          market: '',
          hours: '',
          rating: 0,
          reviews: 0,
          verified: false,
          color: Colors.green,
        ),
      );
      CartStore(prefs: prefs)
        ..add(product, color: 'Синий')
        ..add(product, color: 'Синий');

      final restored = CartStore(prefs: prefs);
      expect(restored.lines.single.qty, 2);
      expect(restored.lines.single.color, 'Синий');
      expect(restored.lines.single.product.photos.single.thumbUrl, '/bazar-media/a_t.webp');
      expect(restored.totalFor('shop-real'), 199);
      expect(Directory.shop('shop-real').name, 'Ak Ýol Trade');
    });

    test('a saved cart that cannot be read is dropped, not a crash', () async {
      SharedPreferences.setMockInitialValues({'cart_v1': '{broken'});
      final store = CartStore(prefs: await SharedPreferences.getInstance());
      expect(store.lines, isEmpty);
    });

    test('the server\'s answers fix the cart: removed products, smaller stock', () {
      Product p(String id) => Product(id: id, shopId: 's', categoryId: 'phones', title: id, description: '', price: 10, stock: 9);
      final cart = CartStore()
        ..add(p('a'))
        ..add(p('b'));
      for (var i = 0; i < 4; i++) {
        cart.add(p('b'));
      }
      cart.removeProducts({'a'});
      expect(cart.lines.map((l) => l.product.id), ['b']);
      cart.limitProduct('b', 2);
      expect(cart.lines.single.qty, 2);
      cart.limitProduct('b', 0);
      expect(cart.lines, isEmpty);
    });
  });

  group('OrdersApi', () {
    test('sends the lines and contacts with an Idempotency-Key; a repeat gets the same order', () async {
      final server = ordersServer();
      final api = await ordersApiOf(server, buyer);
      final phone = await catalogProduct(server, 'Redmi');
      final lines = [CartLine(product: phone, qty: 2)];
      Future<RemoteOrder> place() => api.place(
        lines: lines,
        name: 'Aýna',
        phone: '+99365444555',
        address: 'Aşgabat',
        comment: '',
        key: '6f1c9a52-2b1e-4c7a-9a3e-0d8f4b7c1e22',
      );
      final first = await place();
      final again = await place();
      expect(first.number, 1001);
      expect(again.id, first.id);
      expect(server.orders, hasLength(1));
      expect(server.orderKeys, ['6f1c9a52-2b1e-4c7a-9a3e-0d8f4b7c1e22', '6f1c9a52-2b1e-4c7a-9a3e-0d8f4b7c1e22']);
      expect(first.total, 9700);
      expect(first.actions, [OrderStatus.cancelled]);
      expect(first.events.single.status, OrderStatus.created);
    });

    test('the shop counts its new orders and moves them on', () async {
      final server = ordersServer();
      final buyerApi = await ordersApiOf(server, buyer);
      final shopApi = await ordersApiOf(server, seller);
      final cover = await catalogProduct(server, 'Чехол');
      expect(await shopApi.waitingCount(), 0);
      final order = await buyerApi.place(
        lines: [CartLine(product: cover)],
        name: 'A',
        phone: '+99365444555',
        address: 'X',
        comment: '',
        key: 'k1',
      );
      expect(await shopApi.waitingCount(), 1);
      final moved = await shopApi.move(order.id, OrderStatus.confirmed);
      expect(moved.status, OrderStatus.confirmed);
      expect(moved.actions, [OrderStatus.shipping, OrderStatus.cancelled]);
      expect((await shopApi.shopOrders(ShopOrdersFilter.active)).items.single.customerName, 'A');
    });
  });

  group('SellerOrdersWatch', () {
    test('tells about orders that arrive after it started, not about the old ones', () async {
      final server = ordersServer();
      final buyerApi = await ordersApiOf(server, buyer);
      final cover = await catalogProduct(server, 'Чехол');
      Future<void> order(String key) => buyerApi.place(
        lines: [CartLine(product: cover)],
        name: 'A',
        phone: '+99365444555',
        address: 'X',
        comment: '',
        key: key,
      );
      await order('old');
      final watch = SellerOrdersWatch(await ordersApiOf(server, seller));
      final notices = <int>[];
      watch.onNewOrders = notices.add;
      await watch.refresh();
      expect(watch.waiting, 1);
      expect(notices, isEmpty);
      await order('new-1');
      await order('new-2');
      await watch.refresh();
      expect(watch.waiting, 3);
      expect(notices, [2]);
      watch.stop();
      expect(watch.waiting, 0);
      watch.dispose();
    });

    test('an answer that comes after sign-out leaves no badge', () async {
      final server = ordersServer();
      final buyerApi = await ordersApiOf(server, buyer);
      final cover = await catalogProduct(server, 'Чехол');
      await buyerApi.place(
        lines: [CartLine(product: cover)],
        name: 'A',
        phone: '+99365444555',
        address: 'X',
        comment: '',
        key: 'k',
      );
      final watch = SellerOrdersWatch(await ordersApiOf(server, seller));
      final notices = <int>[];
      watch.onNewOrders = notices.add;
      final pending = watch.refresh();
      watch.stop(); // the seller signs out while the request is on its way
      await pending;
      expect(watch.waiting, 0);
      expect(notices, isEmpty);
      watch.dispose();
    });
  });

  group('screens with the server', () {
    Future<void> addToCart(WidgetTester tester, FakeServer server, String title, {int times = 1}) async {
      final product = await tester.runAsync(() => catalogProduct(server, title));
      for (var i = 0; i < times; i++) {
        appOf(tester).cart.add(product!);
      }
      appOf(tester).tab.value = 2;
      await tester.pumpAndSettle();
    }

    testWidgets('a guest is asked to sign in before ordering', (tester) async {
      final server = ordersServer();
      await pumpApp(tester, prefs: {'locale': 'ru'}, auth: server.auth());
      await addToCart(tester, server, 'Чехол');
      await tester.tap(find.text('Оформить заказ'));
      await tester.pumpAndSettle();
      expect(find.text('Войдите, чтобы оформить заказ'), findsOneWidget);
      expect(server.orders, isEmpty);
    });

    testWidgets('a buyer orders: the order goes to the server, the stock is reserved, the cart is emptied', (tester) async {
      final server = ordersServer();
      final auth = server.auth();
      await tester.runAsync(() => auth.login(phone: buyer, password: password));
      await pumpApp(tester, prefs: {'locale': 'ru'}, auth: auth);
      await addToCart(tester, server, 'Redmi', times: 2);
      await tester.tap(find.text('Оформить заказ'));
      await tester.pumpAndSettle();
      await fillCheckout(tester);
      // The platform is a mall, not a seller: the buyer is told the deal is with the shop.
      expect(find.textContaining('Сделка — между вами и торговцем'), findsOneWidget);
      await tester.tap(find.text('Подтвердить заказ'));
      await tester.pumpAndSettle();

      expect(find.text('Заказ отправлен торговцу'), findsOneWidget);
      expect(find.text('Заказ № 1001'), findsOneWidget);
      expect(find.text('Товар отложен для вас, пока торговец не ответит'), findsOneWidget);
      expect(server.products[seller]!.firstWhere((p) => p['title'] == 'Redmi Note 14')['stock'], 1);
      expect(appOf(tester).cart.lines, isEmpty);
      expect(server.orders.single['customer'], containsPair('phone', buyer));
    });

    testWidgets('a lost answer and a second tap still make one order', (tester) async {
      final server = ordersServer()..loseNextOrderAnswer = true;
      final auth = server.auth();
      await tester.runAsync(() => auth.login(phone: buyer, password: password));
      await pumpApp(tester, prefs: {'locale': 'ru'}, auth: auth);
      await addToCart(tester, server, 'Чехол');
      await tester.tap(find.text('Оформить заказ'));
      await tester.pumpAndSettle();
      await fillCheckout(tester);
      await tester.tap(find.text('Подтвердить заказ'));
      await tester.pumpAndSettle();
      // The order was saved but the answer did not come: the form says so and keeps everything.
      expect(find.text('Нет связи с сервером. Проверьте интернет и попробуйте ещё раз.'), findsOneWidget);
      expect(server.orders, hasLength(1));

      await tester.tap(find.text('Подтвердить заказ'));
      await tester.pumpAndSettle();
      expect(find.text('Заказ № 1001'), findsOneWidget);
      expect(server.orders, hasLength(1));
      expect(server.orderKeys.toSet(), hasLength(1));
    });

    testWidgets('when the stock ran out meanwhile, the cart is corrected and the form says how many are left', (tester) async {
      final server = ordersServer();
      final auth = server.auth();
      await tester.runAsync(() => auth.login(phone: buyer, password: password));
      await pumpApp(tester, prefs: {'locale': 'ru'}, auth: auth);
      await addToCart(tester, server, 'Redmi', times: 3);
      server.products[seller]!.firstWhere((p) => p['title'] == 'Redmi Note 14')['stock'] = 1;
      await tester.tap(find.text('Оформить заказ'));
      await tester.pumpAndSettle();
      await fillCheckout(tester);
      await tester.tap(find.text('Подтвердить заказ'));
      await tester.pumpAndSettle();
      expect(find.text('Столько нет в наличии: осталось 1 шт. Корзина исправлена'), findsOneWidget);
      expect(appOf(tester).cart.lines.single.qty, 1);
      expect(server.orders, isEmpty);
    });

    testWidgets('my orders: the buyer opens the order, sees its history and cancels it', (tester) async {
      final server = ordersServer();
      final api = await tester.runAsync(() => ordersApiOf(server, buyer));
      final cover = await tester.runAsync(() => catalogProduct(server, 'Чехол'));
      await tester.runAsync(
        () => api!.place(
          lines: [CartLine(product: cover!, qty: 2)],
          name: 'Aýna',
          phone: '+99365444555',
          address: 'Aşgabat',
          comment: '',
          key: 'k',
        ),
      );
      final auth = server.auth();
      await tester.runAsync(() => auth.login(phone: buyer, password: password));
      await pumpApp(tester, prefs: {'locale': 'ru'}, auth: auth);
      await tester.tap(find.text('Профиль'));
      await tester.pumpAndSettle();
      await tapText(tester, 'Мои заказы');
      expect(find.text('Заказ № 1001'), findsOneWidget);
      await tester.tap(find.text('Заказ № 1001'));
      await tester.pumpAndSettle();
      expect(find.text('История заказа'), findsOneWidget);

      await tapText(tester, 'Отменить заказ');
      await tester.enterText(find.byType(TextFormField).last, 'Передумала');
      await tester.tap(find.widgetWithText(FilledButton, 'Отменить заказ'));
      await tester.pumpAndSettle();
      expect(find.text('Отменён покупателем: Передумала'), findsOneWidget);
      expect(server.orders.single['status'], 'cancelled');
      expect(server.products[seller]!.firstWhere((p) => p['title'] == 'Чехол')['stock'], 10);
    });

    testWidgets('the shop sees the badge, confirms, ships, delivers; a cancel needs a reason', (tester) async {
      final server = ordersServer();
      final api = await tester.runAsync(() => ordersApiOf(server, buyer));
      final cover = await tester.runAsync(() => catalogProduct(server, 'Чехол'));
      for (final key in ['a', 'b']) {
        await tester.runAsync(
          () => api!.place(
            lines: [CartLine(product: cover!)],
            name: 'Aýna',
            phone: '+99365444555',
            address: 'Aşgabat',
            comment: 'После 18:00',
            key: key,
          ),
        );
      }
      final auth = server.auth();
      await tester.runAsync(() => auth.login(phone: seller, password: password));
      await pumpApp(tester, prefs: {'locale': 'ru'}, auth: auth);
      await tester.tap(find.text('Профиль'));
      await tester.pumpAndSettle();
      expect(find.text('Ждут ответа: 2'), findsOneWidget);

      await tapText(tester, 'Панель торговца');
      await tester.tap(panelTab('Заказы'));
      await tester.pumpAndSettle();
      expect(find.text('Заказ № 1002'), findsOneWidget);
      await tester.tap(find.text('Заказ № 1002'));
      await tester.pumpAndSettle();
      expect(find.text('После 18:00'), findsOneWidget);

      await tapText(tester, 'Подтвердить заказ');
      await tapText(tester, 'Отправить покупателю');
      await tapText(tester, 'Отметить: выдан');
      expect(server.orders.first['status'], 'delivered');
      expect(find.text('Отменить заказ'), findsNothing);

      await goBack(tester);
      await tester.tap(find.text('Заказ № 1001'));
      await tester.pumpAndSettle();
      await tapText(tester, 'Отменить заказ');
      await tester.tap(find.widgetWithText(FilledButton, 'Отменить заказ'));
      await tester.pumpAndSettle();
      expect(find.text('Заполните это поле'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).last, 'Нет в наличии');
      await tester.tap(find.widgetWithText(FilledButton, 'Отменить заказ'));
      await tester.pumpAndSettle();
      expect(server.orders.last['status'], 'cancelled');
      expect(find.text('Отменён магазином: Нет в наличии'), findsOneWidget);
    });

    testWidgets('a new order while the app is open: the shop gets a notice that opens its orders', (tester) async {
      final server = ordersServer();
      final auth = server.auth();
      await tester.runAsync(() => auth.login(phone: seller, password: password));
      await pumpApp(tester, prefs: {'locale': 'ru'}, auth: auth);
      final api = await tester.runAsync(() => ordersApiOf(server, buyer));
      final cover = await tester.runAsync(() => catalogProduct(server, 'Чехол'));
      await tester.runAsync(
        () => api!.place(
          lines: [CartLine(product: cover!)],
          name: 'Aýna',
          phone: '+99365444555',
          address: 'Aşgabat',
          comment: '',
          key: 'n',
        ),
      );
      // Two minutes later the app checks again on its own.
      await tester.pump(const Duration(minutes: 2));
      await tester.pumpAndSettle();
      expect(find.text('Новый заказ в вашем магазине'), findsOneWidget);
      await tester.tap(find.text('Открыть'));
      await tester.pumpAndSettle();
      expect(find.text('Заказ № 1001'), findsOneWidget);
    });
  });
}
