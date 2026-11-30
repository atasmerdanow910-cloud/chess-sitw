import 'package:bazar_tm/app_scope.dart';
import 'package:bazar_tm/core/format/money.dart';
import 'package:bazar_tm/core/push/background_check.dart';
import 'package:bazar_tm/data/catalog.dart';
import 'package:bazar_tm/features/reviews/reviews_ui.dart';
import 'package:bazar_tm/features/shell/root_shell.dart';
import 'package:bazar_tm/features/shop/shop_link_opener.dart';
import 'package:bazar_tm/features/shop/shop_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_server.dart';
import 'helpers.dart';

// Day 8: reviews, the seller's figures, the owner's messages, the shop's link and QR code,
// the "verified trader" mark, and complaints that now really reach the server.

const ownerPhone = '+99362000000';
const sellerPhone = '+99365100001';
const buyerPhone = '+99365100009';
const password = 'Bazar-2026';

/// One shop with two products (seen 120 and 40 times) and a buyer.
FakeServer growthServer() {
  final server = FakeServer()
    ..addUser(sellerPhone, password, name: 'Merdan', role: 'seller')
    ..addUser(buyerPhone, password, name: 'Aýna Orazowa');
  server.shops[sellerPhone]!['name'] = 'Ak Ýol Trade';
  server
    ..addProduct(sellerPhone, 'Redmi Note 14', price: 4850, stock: 3, views: 120)
    ..addProduct(sellerPhone, 'Чехол', price: 99.5, stock: 10, views: 40);
  return server;
}

Map<String, dynamic> productOf(FakeServer server, String title) => server.products[sellerPhone]!.firstWhere((p) => p['title'] == title);

Map<String, dynamic> broadcast(String audience, String title, String body) => {
  'id': 'bc-$title',
  'audience': audience,
  'title': title,
  'body': body,
  'createdAt': DateTime.now().toUtc().toIso8601String(),
  'recipients': 1,
  'pushed': 0,
};

Future<void> signIn(WidgetTester tester, FakeServer server, String phone) async {
  final auth = server.auth();
  await tester.runAsync(() => auth.login(phone: phone, password: password));
  await pumpApp(tester, prefs: {'locale': 'ru'}, auth: auth);
}

Future<void> openProfileItem(WidgetTester tester, String item) async {
  await tester.tap(find.text('Профиль'));
  await tester.pumpAndSettle();
  await tapText(tester, item);
}

Future<void> openPanelTab(WidgetTester tester, String tab) async {
  // The last tabs may be scrolled out of view on a narrow phone.
  await tester.ensureVisible(panelTab(tab));
  await tester.pumpAndSettle();
  await tester.tap(panelTab(tab));
  await tester.pumpAndSettle();
}

/// Scrolls the screen's vertical list until [finder] shows.
Future<void> scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    250,
    scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).last,
  );
  // The last step jumps without a frame: lay it out before tapping.
  await tester.pumpAndSettle();
}

/// A button found by its words (FilledButton.icon and friends are subclasses, so byType misses them).
Finder button(String text) => find.ancestor(of: find.text(text), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton)).first;

Future<void> tapButton(WidgetTester tester, String text) async {
  await tester.ensureVisible(button(text));
  await tester.pumpAndSettle();
  await tester.tap(button(text));
  await tester.pumpAndSettle();
}

AppScope appOf(WidgetTester tester) => AppScope.of(tester.element(find.byType(RootShell)));

void main() {
  group('reviews', () {
    testWidgets('a buyer rates a delivered order in My orders; once the shop answers, the review is locked', (tester) async {
      final server = growthServer();
      server.addDeliveredOrder(buyerPhone, sellerPhone, productOf(server, 'Чехол'));
      await signIn(tester, server, buyerPhone);
      await openProfileItem(tester, 'Мои заказы');
      await tester.tap(find.text('Заказ № 1001'));
      await tester.pumpAndSettle();

      await scrollTo(tester, button('Оценить заказ'));
      await tester.tap(button('Оценить заказ'));
      await tester.pumpAndSettle();
      // Without stars there is nothing to send.
      expect(tester.widget<ButtonStyleButton>(button('Отправить отзыв')).onPressed, isNull);
      await tester.tap(find.byTooltip('Оценка: 4 из 5'));
      await tester.pump();
      await tester.enterText(find.byType(TextField).last, 'Чехол хороший, привезли вовремя');
      await tester.tap(button('Отправить отзыв'));
      await tester.pumpAndSettle();

      expect(find.text('Спасибо! Отзыв опубликован'), findsOneWidget);
      expect(server.reviews.single['rating'], 4);
      expect(server.reviews.single['text'], 'Чехол хороший, привезли вовремя');
      await scrollTo(tester, find.text('Чехол хороший, привезли вовремя'));
      expect(find.text('Ваш отзыв'), findsOneWidget);
      expect(find.text('Изменить отзыв'), findsOneWidget);

      // The shop answers: the buyer sees the answer, and the review can't change any more.
      server.reviews.single
        ..['reply'] = 'Спасибо, ждём снова!'
        ..['repliedAt'] = DateTime.now().toUtc().toIso8601String();
      await goBack(tester);
      await tester.tap(find.text('Заказ № 1001'));
      await tester.pumpAndSettle();
      await scrollTo(tester, find.text('Спасибо, ждём снова!'));
      expect(find.text('Ответ магазина'), findsOneWidget);
      expect(find.text('Изменить отзыв'), findsNothing);
      expect(find.text('Магазин ответил — отзыв больше не меняется'), findsOneWidget);
    });

    testWidgets('an order handed over more than 30 days ago can no longer be rated', (tester) async {
      final server = growthServer();
      server.addDeliveredOrder(buyerPhone, sellerPhone, productOf(server, 'Чехол'), daysAgo: 31);
      await signIn(tester, server, buyerPhone);
      await openProfileItem(tester, 'Мои заказы');
      await tester.tap(find.text('Заказ № 1001'));
      await tester.pumpAndSettle();
      expect(find.text('Оценить заказ'), findsNothing);
    });

    testWidgets('the shop page shows the average, stars per level and the reviews; a review can be reported', (tester) async {
      final server = growthServer();
      final cover = productOf(server, 'Чехол');
      server
        ..addReview(server.addDeliveredOrder(buyerPhone, sellerPhone, cover), 5, text: 'Отличный магазин')
        ..addReview(server.addDeliveredOrder(buyerPhone, sellerPhone, cover), 3, text: 'Долго ждал доставку');
      await signIn(tester, server, buyerPhone);
      await tester.tap(find.text('Каталог'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Магазины'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ak Ýol Trade'));
      await tester.pumpAndSettle();

      await scrollTo(tester, find.text('Отличный магазин'));
      expect(find.text('4.0'), findsWidgets);
      expect(find.text('Долго ждал доставку'), findsOneWidget);
      expect(find.bySemanticsLabel('5: 1'), findsOneWidget);
      expect(find.bySemanticsLabel('3: 1'), findsOneWidget);
      expect(find.bySemanticsLabel('1: 0'), findsOneWidget);
      // A short name only: never the phone or the full name.
      expect(find.textContaining('Aýna O.'), findsWidgets);
      expect(find.textContaining('Orazowa'), findsNothing);

      // A review that breaks the rules goes to the owner (its own flag, not the shop's one in the app bar).
      await tester.tap(find.descendant(of: find.byType(ReviewTile).first, matching: find.byTooltip('Пожаловаться')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Оскорбления'));
      await tester.pump();
      await tester.tap(button('Отправить'));
      await tester.pumpAndSettle();
      expect(find.text('Жалоба отправлена владельцу площадки'), findsOneWidget);
      expect(server.reports.single['targetType'], 'review');
      expect(server.reviews.map((r) => r['id']), contains(server.reports.single['targetId']));
      expect(server.reports.single['reason'], 'rude');
    });

    testWidgets('the product page shows the reviews of orders with that product', (tester) async {
      final server = growthServer();
      server
        ..addReview(server.addDeliveredOrder(buyerPhone, sellerPhone, productOf(server, 'Чехол')), 5, text: 'Чехол как на фото')
        ..addReview(server.addDeliveredOrder(buyerPhone, sellerPhone, productOf(server, 'Redmi Note 14')), 2, text: 'Телефон грелся');
      await pumpApp(tester, prefs: {'locale': 'ru'}, auth: server.auth());
      await tester.tap(find.text('Каталог'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Чехол'));
      await tester.pumpAndSettle();
      await scrollTo(tester, find.text('Чехол как на фото'));
      expect(find.text('Телефон грелся'), findsNothing);
      // A guest reads reviews but has no complaint button on them.
      expect(find.descendant(of: find.byType(ReviewTile), matching: find.byTooltip('Пожаловаться')), findsNothing);
    });

    testWidgets('the shop answers a review once in its panel; the tab shows how many wait', (tester) async {
      final server = growthServer();
      final cover = productOf(server, 'Чехол');
      server
        ..addReview(server.addDeliveredOrder(buyerPhone, sellerPhone, cover), 5, text: 'Всё отлично', reply: 'Спасибо!')
        ..addReview(server.addDeliveredOrder(buyerPhone, sellerPhone, cover), 2, text: 'Чехол треснул');
      await signIn(tester, server, sellerPhone);
      await openProfileItem(tester, 'Панель торговца');
      await openPanelTab(tester, 'Отзывы');

      expect(find.text('Ждут ответа: 1'), findsOneWidget);
      expect(find.text('Чехол треснул'), findsOneWidget);
      // Only the review without an answer has the button.
      final replyButtons = find.ancestor(of: find.text('Ответить'), matching: find.byWidgetPredicate((w) => w is TextButton));
      expect(replyButtons, findsOneWidget);
      await tester.tap(replyButtons);
      await tester.pumpAndSettle();
      expect(find.text('Ответить можно один раз'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, 'Простите! Заменим чехол бесплатно');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Ответить'));
      await tester.pumpAndSettle();

      expect(find.text('Ответ опубликован'), findsOneWidget);
      expect(server.reviews.firstWhere((r) => r['text'] == 'Чехол треснул')['reply'], 'Простите! Заменим чехол бесплатно');
      expect(find.text('Ждут ответа: 0'), findsOneWidget);
      expect(find.text('Простите! Заменим чехол бесплатно'), findsOneWidget);
    });
  });

  group('complaints', () {
    testWidgets('complaints about a product and a shop reach the server', (tester) async {
      // Before day 8 these two buttons only said "sent": nothing reached the owner.
      final server = growthServer();
      await signIn(tester, server, buyerPhone);
      await tester.tap(find.text('Каталог'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Redmi Note 14'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Пожаловаться'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Мошенничество'));
      await tester.pump();
      await tester.enterText(find.byType(TextField).last, 'Просит предоплату');
      await tester.tap(button('Отправить'));
      await tester.pumpAndSettle();
      expect(find.text('Жалоба отправлена владельцу площадки'), findsOneWidget);
      expect(server.reports.single, {
        'targetType': 'product',
        'targetId': productOf(server, 'Redmi Note 14')['id'],
        'reason': 'fraud',
        'note': 'Просит предоплату',
        'reporter': buyerPhone,
      });

      await scrollTo(tester, find.text('В магазин'));
      await tester.tap(find.text('В магазин'));
      await tester.pumpAndSettle();
      expect(find.byType(ShopScreen), findsOneWidget);
      await tester.tap(find.byTooltip('Пожаловаться').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Другое'));
      await tester.pump();
      await tester.tap(button('Отправить'));
      await tester.pumpAndSettle();
      expect(server.reports, hasLength(2));
      expect(server.reports.last, containsPair('targetType', 'shop'));
      expect(server.reports.last, containsPair('targetId', server.shops[sellerPhone]!['id']));
      expect(server.reports.last, containsPair('reason', 'other'));
    });

    testWidgets('a guest is asked to sign in first, and nothing is sent', (tester) async {
      final server = growthServer();
      await pumpApp(tester, prefs: {'locale': 'ru'}, auth: server.auth());
      await tester.tap(find.text('Каталог'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Redmi Note 14'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Пожаловаться'));
      await tester.pumpAndSettle();
      expect(find.text('Войдите, чтобы пожаловаться'), findsOneWidget);
      expect(server.reports, isEmpty);
    });
  });

  group('seller', () {
    testWidgets('the overview shows views, orders by status, money, the rating and what sells', (tester) async {
      final server = growthServer();
      final phone = productOf(server, 'Redmi Note 14');
      server
        ..addReview(server.addDeliveredOrder(buyerPhone, sellerPhone, phone, qty: 2), 5, text: 'Отлично')
        ..addDeliveredOrder(buyerPhone, sellerPhone, productOf(server, 'Чехол'));
      await signIn(tester, server, sellerPhone);
      await openProfileItem(tester, 'Панель торговца');

      await scrollTo(tester, find.text('Просмотры'));
      expect(find.text('160'), findsOneWidget);
      expect(find.text('Заказов всего'), findsOneWidget);
      expect(find.text(formatTmt(2 * 4850 + 99.5)), findsOneWidget);
      expect(find.text('5.0 (1)'), findsOneWidget);
      await scrollTo(tester, find.text('Новых 0 · в работе 0 · выдано 2 · отменено 0'));
      await scrollTo(tester, find.text('Чаще смотрят'));
      await scrollTo(tester, find.text('Просмотров: 120'));
      await scrollTo(tester, find.text('2 шт.'));
      expect(server.paths, contains('GET /seller/stats'));
    });

    testWidgets('the shop tab opens the QR code and the link; copying puts the link on the clipboard', (tester) async {
      final server = growthServer();
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      // Android's share sheet (MainActivity): true when it opened.
      const share = MethodChannel('bazar/share');
      final shared = <Map<Object?, Object?>>[];
      var shareOpens = true;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(share, (call) async {
        shared.add(call.arguments as Map<Object?, Object?>);
        return shareOpens;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(share, null));
      server.shops[sellerPhone]!['verified'] = true;
      await signIn(tester, server, sellerPhone);
      await openProfileItem(tester, 'Панель торговца');
      await openPanelTab(tester, 'Магазин');
      // The owner's mark, as buyers see it.
      expect(find.text('Проверенный торговец'), findsOneWidget);
      await tester.tap(find.text('Ссылка и QR-код магазина'));
      await tester.pumpAndSettle();

      expect(find.byType(QrImageView), findsOneWidget);
      expect(find.text('https://api.test/s/aaaaaaa1'), findsOneWidget);
      await tapButton(tester, 'Скопировать ссылку');
      expect(copied, 'https://api.test/s/aaaaaaa1');
      expect(find.text('Скопировано'), findsOneWidget);

      // "Share" hands the shop's name and link to Imo, SMS and the like.
      copied = null;
      await tapButton(tester, 'Поделиться');
      expect(shared.single['text'], 'Ak Ýol Trade в Bazar TM: https://api.test/s/aaaaaaa1');
      expect(copied, isNull);
      // Where no share sheet opens, the link is copied instead.
      shareOpens = false;
      await tapButton(tester, 'Поделиться');
      expect(copied, 'https://api.test/s/aaaaaaa1');
    });
  });

  group('shop link', () {
    test('only /s/ with 8 letters or digits is a shop link', () {
      expect(shopCodeOf('/s/3f9a2c1b'), '3f9a2c1b');
      expect(shopCodeOf('/s/3F9A2C1B/'), '3f9a2c1b');
      expect(shopCodeOf('/s/3f9a2c1'), isNull);
      expect(shopCodeOf('/s/3f9a2c1b/x'), isNull);
      expect(shopCodeOf('/s/3f9a-c1b'), isNull);
      expect(shopCodeOf('/'), isNull);
      expect(shopCodeOf(null), isNull);
    });

    testWidgets('the app started from a shop link shows that shop; back leads to the home screen', (tester) async {
      final server = growthServer();
      tester.binding.platformDispatcher.defaultRouteNameTestValue = '/s/aaaaaaa1';
      addTearDown(tester.binding.platformDispatcher.clearDefaultRouteNameTestValue);
      await pumpApp(tester, prefs: {'locale': 'ru'}, auth: server.auth());

      expect(server.paths, contains('GET /catalog/shops/by-code/aaaaaaa1'));
      expect(find.byType(ShopScreen), findsOneWidget);
      expect(find.text('Ak Ýol Trade'), findsWidgets);
      await goBack(tester);
      expect(find.byType(ShopScreen), findsNothing);
      expect(find.byType(RootShell), findsOneWidget);
    });

    testWidgets('a link that arrives while the app is open opens the shop too', (tester) async {
      final server = growthServer();
      await pumpApp(tester, prefs: {'locale': 'ru'}, auth: server.auth());
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        SystemChannels.navigation.name,
        SystemChannels.navigation.codec.encodeMethodCall(
          const MethodCall('pushRouteInformation', {'location': '/s/aaaaaaa1', 'state': null}),
        ),
        (_) {},
      );
      await tester.pumpAndSettle();
      expect(find.byType(ShopScreen), findsOneWidget);
    });

    testWidgets('a link to a shop that is gone says so', (tester) async {
      final server = growthServer();
      tester.binding.platformDispatcher.defaultRouteNameTestValue = '/s/0000beef';
      addTearDown(tester.binding.platformDispatcher.clearDefaultRouteNameTestValue);
      await pumpApp(tester, prefs: {'locale': 'ru'}, auth: server.auth());
      expect(find.text('Ссылка на магазин не найдена'), findsOneWidget);
      expect(find.byType(ShopScreen), findsNothing);
    });
  });

  group('messages from the platform', () {
    testWidgets('the owner writes to all sellers; that group waits a day, the other does not', (tester) async {
      final server = FakeServer()
        ..addUser(ownerPhone, password, name: 'Owner', role: 'owner')
        ..addUser(sellerPhone, password, name: 'Merdan', role: 'seller')
        ..addUser(buyerPhone, password, name: 'Aýna');
      await signIn(tester, server, ownerPhone);
      await openProfileItem(tester, 'Панель владельца');
      await openPanelTab(tester, 'Ещё');
      await tapText(tester, 'Рассылки');
      expect(find.text('Рассылок ещё не было'), findsOneWidget);

      await tester.tap(button('Новая рассылка'));
      await tester.pumpAndSettle();
      expect(find.text('Получат: 1'), findsOneWidget);
      expect(tester.widget<ButtonStyleButton>(button('Отправить')).onPressed, isNull);
      await tester.enterText(find.widgetWithText(TextField, 'Заголовок'), 'Рынок закрыт в понедельник');
      await tester.enterText(find.widgetWithText(TextField, 'Текст сообщения'), 'Санитарный день. Заказы примем во вторник.');
      await tester.pump();
      await tester.tap(button('Отправить'));
      await tester.pumpAndSettle();
      // Asked first: it can't be taken back.
      expect(find.text('Отправить 1 человеку?'), findsOneWidget);
      // The dialog's button: the sheet's own one is under it.
      await tester.tap(find.widgetWithText(FilledButton, 'Отправить').last);
      await tester.pumpAndSettle();

      expect(find.text('Рассылка отправлена'), findsOneWidget);
      expect(server.broadcasts.single['audience'], 'sellers');
      expect(server.broadcasts.single['body'], 'Санитарный день. Заказы примем во вторник.');
      expect(find.text('Рынок закрыт в понедельник'), findsOneWidget);
      expect(find.text('Аккаунтов: 1 · push: 0'), findsOneWidget);

      // Sellers had theirs today; buyers have not.
      await tester.tap(button('Новая рассылка'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Следующую этой группе — после'), findsOneWidget);
      await tester.tap(find.text('Покупателям'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Следующую этой группе'), findsNothing);
      expect(find.text('Получат: 1'), findsOneWidget);
    });

    testWidgets('a buyer sees a new message on the home screen; opening the list marks it seen', (tester) async {
      final server = growthServer();
      server.broadcasts
        ..add(broadcast('buyers', 'Скидки к празднику', 'Во всех магазинах до 31 декабря.'))
        ..add(broadcast('sellers', 'Только для торговцев', 'Покупатели это не видят.'));
      await signIn(tester, server, buyerPhone);
      expect(find.text('Новые сообщения площадки: 1'), findsOneWidget);
      await tester.tap(find.text('Новые сообщения площадки: 1'));
      await tester.pumpAndSettle();

      expect(find.text('Скидки к празднику'), findsOneWidget);
      expect(find.text('Во всех магазинах до 31 декабря.'), findsOneWidget);
      expect(find.text('Только для торговцев'), findsNothing);
      expect(find.text('Новое'), findsOneWidget);
      expect(server.announcementsSeen, contains(buyerPhone));
      await goBack(tester);
      expect(find.text('Новые сообщения площадки: 1'), findsNothing);
    });

    testWidgets('a message sent while the app is open shows up at once, only for its group', (tester) async {
      final server = growthServer();
      await signIn(tester, server, sellerPhone);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(server.sockets[sellerPhone], isNotEmpty);

      server.broadcasts.add(broadcast('buyers', 'Покупателям', 'Не для торговца'));
      server.push(sellerPhone, {'t': 'announcement', 'audience': 'buyers'});
      await tester.pump();
      await tester.pumpAndSettle();
      expect(appOf(tester).announcements.unread, 0);

      server.broadcasts.add(broadcast('sellers', 'Новые правила фото', 'Фото не меньше 800 px.'));
      server.push(sellerPhone, {'t': 'announcement', 'audience': 'sellers'});
      await tester.pump();
      await tester.pumpAndSettle();
      expect(appOf(tester).announcements.unread, 1);
      expect(find.text('Новые сообщения площадки: 1'), findsOneWidget);
    });

    test('the background check tells about a new message once (phones without Google)', () async {
      final server = growthServer();
      final auth = server.auth();
      await auth.login(phone: buyerPhone, password: password);
      final key = (await auth.api.put('/devices/current', {'platform': 'android'}))['pollToken'] as String;
      SharedPreferences.setMockInitialValues({'locale': 'ru'});
      final prefs = await SharedPreferences.getInstance();
      final shown = <String>[];
      Future<void> check() => runBackgroundCheck(
        baseUrl: FakeServer.baseUrl,
        client: server.client,
        prefs: prefs,
        readToken: () async => key,
        forgetToken: () async {},
        notify: (id, body, payload) async => shown.add('$id $payload: $body'),
      );

      await check();
      expect(shown, isEmpty);
      server.broadcasts.add(broadcast('buyers', 'Скидки', 'До конца недели'));
      await check();
      expect(shown, ['4 announcements: Новое сообщение от площадки']);
      await check();
      expect(shown, hasLength(1));
    });
  });

  group('owner', () {
    testWidgets('marks a shop as a verified trader', (tester) async {
      final server = FakeServer()
        ..addUser(ownerPhone, password, name: 'Owner', role: 'owner')
        ..addUser(sellerPhone, password, name: 'Merdan', role: 'seller');
      await signIn(tester, server, ownerPhone);
      await openProfileItem(tester, 'Панель владельца');
      await openPanelTab(tester, 'Магазины');
      await tester.tap(find.text(server.shops[sellerPhone]!['name'] as String));
      await tester.pumpAndSettle();

      final verified = find.widgetWithText(SwitchListTile, 'Проверенный торговец');
      await scrollTo(tester, verified);
      expect(find.text('Значок виден покупателям у магазина и его товаров'), findsOneWidget);
      await tester.tap(verified);
      await tester.pumpAndSettle();
      expect(server.shops[sellerPhone]!['verified'], isTrue);
      expect(tester.widget<SwitchListTile>(verified).value, isTrue);
    });

    testWidgets('a complaint about a review: the owner reads its stars and text and hides it', (tester) async {
      final server = FakeServer()
        ..addUser(ownerPhone, password, name: 'Owner', role: 'owner')
        ..addUser(sellerPhone, password, name: 'Merdan', role: 'seller')
        ..addUser(buyerPhone, password, name: 'Aýna');
      final cover = server.addProduct(sellerPhone, 'Чехол');
      final review = server.addReview(server.addDeliveredOrder(buyerPhone, sellerPhone, cover), 1, text: 'Продавец — обманщик!!!');
      server.ownerReports.add({
        'id': 'rep-1',
        'targetType': 'review',
        'targetId': review['id'],
        'reason': 'rude',
        'note': '',
        'status': 'open',
        'resolution': null,
        'ownerNote': '',
        'reporter': {'id': 'u2', 'name': 'Merdan'},
        'target': {
          'exists': true,
          'shop': {'id': server.shops[sellerPhone]!['id'], 'name': 'Ak Ýol', 'status': 'active'},
          'review': {'id': review['id'], 'rating': 1, 'text': 'Продавец — обманщик!!!', 'hidden': false},
          'user': {'id': 'u3', 'name': 'Aýna', 'role': 'buyer', 'isBlocked': false},
        },
        'sameTarget': 1,
        'actions': ['dismiss', 'hide_review', 'block_user'],
        'createdAt': '2026-11-20T10:05:00.000Z',
        'resolvedAt': null,
      });
      await signIn(tester, server, ownerPhone);
      await openProfileItem(tester, 'Панель владельца');
      await openPanelTab(tester, 'Жалобы');
      await tester.tap(find.text('Оценка: 1 из 5 · Ak Ýol'));
      await tester.pumpAndSettle();

      expect(find.text('«Продавец — обманщик!!!»'), findsOneWidget);
      await scrollTo(tester, button('Скрыть отзыв'));
      await tester.tap(button('Скрыть отзыв'));
      await tester.pumpAndSettle();
      expect(server.resolutions.single, containsPair('action', 'hide_review'));
      expect(review['hidden'], isTrue);
      // A hidden review no longer counts in the shop's rating.
      final shop = await tester.runAsync(() => RemoteCatalog(server.auth().api).shop(server.shops[sellerPhone]!['id'] as String));
      expect(shop!.reviews, 0);
    });
  });
}
