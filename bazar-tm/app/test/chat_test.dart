import 'package:bazar_tm/app_scope.dart';
import 'package:bazar_tm/core/platform/device_files.dart';
import 'package:bazar_tm/data/catalog.dart';
import 'package:bazar_tm/data/chat_outbox.dart';
import 'package:bazar_tm/data/chat_remote.dart';
import 'package:bazar_tm/data/chat_socket.dart';
import 'package:bazar_tm/features/orders/remote_orders.dart';
import 'package:bazar_tm/features/product/product_screen.dart';
import 'package:bazar_tm/features/shell/root_shell.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_server.dart';
import 'helpers.dart';

const seller = '+99365100001';
const buyer = '+99365100009';
const password = 'Bazar-2026';
const shopName = 'Ak Ýol Trade';

FakeServer chatServer() {
  final server = FakeServer()
    ..addUser(seller, password, name: 'Merdan', role: 'seller')
    ..addUser(buyer, password, name: 'Aýna');
  server.shops[seller]!['name'] = shopName;
  server.addProduct(seller, 'Redmi Note 14', price: 4850, stock: 3);
  return server;
}

AppScope appOf(WidgetTester tester) => AppScope.of(tester.element(find.byType(RootShell)));

Future<void> signedInApp(WidgetTester tester, FakeServer server, String phone) async {
  final auth = server.auth();
  await tester.runAsync(() => auth.login(phone: phone, password: password));
  await pumpApp(tester, prefs: {'locale': 'ru'}, auth: auth);
}

Future<void> push(WidgetTester tester, Widget screen) async {
  Navigator.of(tester.element(find.byType(RootShell))).push(MaterialPageRoute<void>(builder: (_) => screen));
  await tester.pumpAndSettle();
}

/// Lets the "read" pause (300 ms) and the network answers pass.
Future<void> settle(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pumpAndSettle();
}

Future<void> typeAndSend(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField).last, text);
  await tester.pump();
  await tester.tap(find.byTooltip('Отправить'));
  await settle(tester);
}

void main() {
  group('outbox', () {
    test('keeps waiting messages on the phone and sends them once, also after a lost answer', () async {
      final server = chatServer();
      final auth = server.auth();
      await auth.login(phone: buyer, password: password);
      final api = ChatApi(auth.api);
      final shopId = server.shops[seller]!['id'] as String;
      final thread = await api.openWithShop(shopId);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final files = MemoryFiles();

      server.offline = true;
      final outbox = ChatOutbox(api: api, files: files, prefs: prefs);
      await outbox.adopt('u2');
      await outbox.add(
        OutboxItem(
          clientId: '0b9c1c55-4a87-4b5e-9a57-0d63ac1e0001',
          conversationId: thread.id,
          kind: ChatKind.text,
          text: 'Есть синий?',
          createdAt: DateTime.now(),
        ),
      );
      expect(outbox.items.single.state, OutboxState.waiting);
      expect(outbox.waitingForNetwork, isTrue);
      outbox.dispose();

      // The app restarts: the message is still there and goes out when the network is back.
      server
        ..offline = false
        ..loseNextMessageAnswer = true;
      final again = ChatOutbox(api: api, files: files, prefs: prefs);
      expect(again.items.single.text, 'Есть синий?');
      await again.flush(); // the answer is lost: still waiting
      expect(again.items, hasLength(1));
      final sent = <ChatMessageRemote>[];
      again.onSent = sent.add;
      await again.flush(); // the repeat gets the same message back
      expect(again.isEmpty, isTrue);
      expect(sent.single.text, 'Есть синий?');
      expect(server.chats[thread.id]!['messages'], hasLength(1));

      // Another account on this phone starts with an empty queue.
      server.offline = true;
      await again.add(
        OutboxItem(
          clientId: '0b9c1c55-4a87-4b5e-9a57-0d63ac1e0002',
          conversationId: thread.id,
          kind: ChatKind.text,
          text: 'x',
          createdAt: DateTime.now(),
        ),
      );
      await again.adopt('u7');
      expect(again.isEmpty, isTrue);
      again.dispose();
    });

    test('a refused message is marked failed and can be tried again or deleted', () async {
      final server = chatServer();
      final auth = server.auth();
      await auth.login(phone: buyer, password: password);
      final api = ChatApi(auth.api);
      final thread = await api.openWithShop(server.shops[seller]!['id'] as String);
      server.chats[thread.id]!['blockedByShop'] = true;
      final outbox = ChatOutbox(api: api, files: MemoryFiles());
      await outbox.add(
        OutboxItem(
          clientId: '0b9c1c55-4a87-4b5e-9a57-0d63ac1e0003',
          conversationId: thread.id,
          kind: ChatKind.text,
          text: 'Алло',
          createdAt: DateTime.now(),
        ),
      );
      expect(outbox.items.single.state, OutboxState.failed);
      expect(outbox.items.single.error, 'chat_blocked');
      server.chats[thread.id]!['blockedByShop'] = false;
      outbox.retry('0b9c1c55-4a87-4b5e-9a57-0d63ac1e0003');
      await Future<void>.delayed(Duration.zero);
      await outbox.flush();
      expect(outbox.isEmpty, isTrue);
      expect(server.chats[thread.id]!['messages'], hasLength(1));
      outbox.dispose();
    });
  });

  group('socket', () {
    test('signs in by the first frame, reconnects after a drop and after an expired token', () async {
      final server = chatServer();
      final auth = server.auth();
      await auth.login(phone: buyer, password: password);
      final socket = ChatSocket(uri: auth.api.socketUri, token: () => auth.api.accessToken, refresh: auth.refreshAccess);
      Future<void> until(bool Function() check) async {
        for (var i = 0; i < 100 && !check(); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect(check(), isTrue);
      }

      socket.start();
      await until(() => socket.online);
      expect(server.sockets[buyer], hasLength(1));

      await server.dropSockets(buyer);
      await until(() => !socket.online);
      await until(() => socket.online); // back after about a second

      // The access token expired meanwhile: the server says 4401, the app refreshes and comes back.
      server.expireAccessTokens();
      final refreshes = server.refreshCalls;
      await server.dropSockets(buyer);
      await until(() => socket.online && server.refreshCalls > refreshes);
      socket.dispose();
    });
  });

  group('screens', () {
    testWidgets('a buyer writes about a product; the reply comes at once; ticks show delivery and reading', (tester) async {
      final server = chatServer();
      await signedInApp(tester, server, buyer);
      final product = await tester.runAsync(() => RemoteCatalog(appOf(tester).auth.api).products(const ProductQuery(search: 'Redmi')));
      await push(tester, ProductScreen(product: product!.items.single));
      await tester.tap(find.text('Написать').first);
      await settle(tester);

      expect(find.text(shopName), findsWidgets);
      expect(find.text('О товаре: Redmi Note 14'), findsOneWidget);
      await typeAndSend(tester, 'Есть синий?');

      final chat = server.chats.values.single;
      final sent = (chat['messages'] as List).single as Map<String, dynamic>;
      expect(sent['text'], 'Есть синий?');
      expect(sent['product'], containsPair('title', 'Redmi Note 14'));
      expect(find.text('Есть синий?'), findsOneWidget);
      expect(find.byIcon(Icons.done_rounded), findsOneWidget); // on the server, not yet on the shop's phone

      // The shop's phone gets it and the shop reads it: two ticks.
      server.readAs(chat['id'] as String, seller, 1);
      await settle(tester);
      expect(find.byIcon(Icons.done_all_rounded), findsOneWidget);

      // The reply arrives over the WebSocket; the open conversation counts it as read.
      server.postMessage(chat['id'] as String, seller, text: 'Да, есть синий и чёрный');
      await settle(tester);
      expect(find.text('Да, есть синий и чёрный'), findsOneWidget);
      expect(chat['buyerRead'], 2);
    });

    testWidgets('the Chats tab: unread conversations on the badge, "typing", read when opened', (tester) async {
      final server = chatServer();
      final id = server.openChat(buyer, seller);
      server.postMessage(id, seller, text: 'Здравствуйте! Ваш заказ готов');
      await signedInApp(tester, server, buyer);
      await settle(tester);
      expect(appOf(tester).chatHub.unreadConversations, 1);

      appOf(tester).tab.value = 3;
      await tester.pumpAndSettle();
      expect(find.text(shopName), findsOneWidget);
      expect(find.text('Здравствуйте! Ваш заказ готов'), findsOneWidget);

      server.push(buyer, {'t': 'typing', 'conversationId': id});
      // The event arrives after the first frame; the second one shows it.
      await tester.pump();
      await tester.pump();
      expect(find.text('печатает…'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
      expect(find.text('печатает…'), findsNothing);

      await tester.tap(find.text(shopName));
      await settle(tester);
      expect(find.byType(TextField), findsOneWidget);
      expect(server.chats[id]!['buyerRead'], 1);
      await goBack(tester);
      expect(appOf(tester).chatHub.unreadConversations, 0);
    });

    testWidgets('without network a message waits with a clock and goes once the network is back', (tester) async {
      final server = chatServer();
      final id = server.openChat(buyer, seller);
      server.postMessage(id, seller, text: 'Добрый день');
      await signedInApp(tester, server, buyer);
      appOf(tester).tab.value = 3;
      await settle(tester);
      await tester.tap(find.text(shopName));
      await settle(tester);

      server.offline = true;
      await typeAndSend(tester, 'Привезите завтра');
      expect(find.text('Привезите завтра'), findsOneWidget);
      expect(find.byIcon(Icons.schedule_rounded), findsOneWidget);
      expect(find.text('Нет связи — отправим, когда появится'), findsOneWidget);

      server.offline = false;
      await tester.pump(ChatOutbox.retryAfter + const Duration(seconds: 1));
      await settle(tester);
      expect((server.chats[id]!['messages'] as List).map((m) => m['text']), ['Добрый день', 'Привезите завтра']);
      expect(find.text('Привезите завтра'), findsOneWidget);
      expect(find.byIcon(Icons.schedule_rounded), findsNothing);
    });

    testWidgets('the shop writes first to the buyer of an order, with the order card', (tester) async {
      final server = chatServer();
      final buyerAuth = server.auth();
      await tester.runAsync(() async {
        await buyerAuth.login(phone: buyer, password: password);
        final product = (await RemoteCatalog(buyerAuth.api).products(const ProductQuery(search: 'Redmi'))).items.single;
        await buyerAuth.api.postWith('/orders', {
          'items': [
            {'productId': product.id, 'qty': 1},
          ],
          'customerName': 'Aýna',
          'customerPhone': buyer,
          'address': 'Aşgabat',
        });
      });
      final order = server.orders.single;
      await signedInApp(tester, server, seller);
      await push(tester, RemoteOrderScreen(orderId: order['id'] as String, forShop: true));
      await tester.scrollUntilVisible(find.text('Написать покупателю'), 200, scrollable: find.byType(Scrollable).last);
      await tester.tap(find.text('Написать покупателю'));
      await settle(tester);

      expect(find.text('Aýna'), findsWidgets);
      expect(find.text('О заказе Заказ № ${order['number']}'), findsOneWidget);
      await typeAndSend(tester, 'Уточните, пожалуйста, адрес');
      final message = ((server.chats.values.single['messages'] as List).single as Map<String, dynamic>);
      expect(message['order'], containsPair('number', order['number']));
      expect(message['side'], 'shop');
    });

    testWidgets('blocking hides the composer until unblocked', (tester) async {
      final server = chatServer();
      final id = server.openChat(buyer, seller);
      server.postMessage(id, seller, text: 'Реклама!');
      await signedInApp(tester, server, buyer);
      appOf(tester).tab.value = 3;
      await settle(tester);
      await tester.tap(find.text(shopName));
      await settle(tester);

      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Заблокировать').last);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Заблокировать'));
      await settle(tester);
      expect(find.text('Вы заблокировали этот диалог'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(server.chats[id]!['blockedByBuyer'], isTrue);

      await tester.tap(find.text('Разблокировать'));
      await settle(tester);
      expect(find.byType(TextField), findsOneWidget);
      expect(server.chats[id]!['blockedByBuyer'], isFalse);
    });

    testWidgets('a guest is asked to sign in before writing', (tester) async {
      final server = chatServer();
      await pumpApp(tester, prefs: {'locale': 'ru'}, auth: server.auth());
      final product = await tester.runAsync(() => RemoteCatalog(appOf(tester).auth.api).products(const ProductQuery(search: 'Redmi')));
      await push(tester, ProductScreen(product: product!.items.single));
      await tester.tap(find.text('Написать').first);
      await tester.pumpAndSettle();
      expect(find.text('Войдите, чтобы написать торговцу'), findsOneWidget);
      expect(server.chats, isEmpty);
    });
  });
}
