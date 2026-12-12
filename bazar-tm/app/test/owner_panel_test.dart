import 'package:bazar_tm/core/push/background_check.dart';
import 'package:bazar_tm/features/owner/owner_shops.dart' show addMonths;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_server.dart';
import 'helpers.dart';

const ownerPhone = '+99362000000';
const sellerPhone = '+99365123456';
const password = 'Bazar-2026';
const shopName = 'Ak Ýol Trade — elektronika we telefonlar';

/// A button found by its words (FilledButton.icon and friends are subclasses, so byType misses them).
Finder button(String text) => find.ancestor(of: find.text(text), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton)).first;

Map<String, dynamic> message(int seq, String side, String text) => {
  'id': 'm-$seq',
  'conversationId': 'c-1',
  'seq': seq,
  'side': side,
  'fromMe': false,
  'kind': 'text',
  'text': text,
  'media': null,
  'product': null,
  'order': null,
  'clientId': null,
  'createdAt': DateTime.utc(2026, 11, 20, 10, seq).toIso8601String(),
};

/// A complaint about a rude chat message, with the short piece of the chat the owner may read.
Map<String, dynamic> chatComplaint() => {
  'id': 'r-1',
  'targetType': 'message',
  'targetId': 'm-2',
  'reason': 'rude',
  'note': 'Грубит',
  'status': 'open',
  'resolution': null,
  'ownerNote': '',
  'reporter': {'id': 'u9', 'name': 'Merdan'},
  'target': {
    'exists': true,
    'shop': {'id': 's-1', 'name': 'Ak Ýol', 'status': 'active'},
    'product': null,
    'user': {'id': 'u3', 'name': 'Aýna', 'role': 'buyer', 'isBlocked': false},
    'buyer': {'id': 'u3', 'name': 'Aýna'},
    'conversationId': 'c-1',
  },
  'sameTarget': 1,
  'actions': ['dismiss', 'block_shop', 'block_user'],
  'createdAt': '2026-11-20T10:05:00.000Z',
  'resolvedAt': null,
  'chat': {
    'conversationId': 'c-1',
    'focusSeq': 2,
    'messages': [message(1, 'buyer', 'Здравствуйте'), message(2, 'buyer', 'Грубое слово'), message(3, 'shop', 'Пожалуйста, вежливо')],
  },
};

Future<FakeServer> openOwnerPanel(WidgetTester tester, {void Function(FakeServer server)? setUp}) async {
  final server = FakeServer()
    ..addUser(ownerPhone, password, name: 'Owner', role: 'owner')
    ..addUser(sellerPhone, password, name: 'Merdan', role: 'seller');
  setUp?.call(server);
  final auth = server.auth();
  await tester.runAsync(() => auth.login(phone: ownerPhone, password: password));
  await pumpApp(tester, prefs: {'locale': 'ru'}, auth: auth);
  await tester.tap(find.text('Профиль'));
  await tester.pumpAndSettle();
  await tapText(tester, 'Панель владельца');
  return server;
}

void main() {
  group('owner panel', () {
    testWidgets('shows what needs the owner, finds a shop that must pay, records a payment and undoes it', (tester) async {
      final server = await openOwnerPanel(
        tester,
        setUp: (s) {
          s.paidFor(sellerPhone, 3);
          s.ownerReports.add(chatComplaint());
        },
      );
      expect(find.text('Жалобы ждут решения: 1'), findsOneWidget);
      expect(find.text('Магазинам пора платить: 1'), findsOneWidget);
      expect(find.text('Заказы за 14 дней'), findsOneWidget);

      await tapText(tester, 'Магазинам пора платить: 1');
      expect(server.queries, contains('GET /admin/shops?state=ending&limit=30&offset=0'));
      expect(find.text(shopName), findsOneWidget);
      await tapText(tester, shopName);
      expect(find.text('Торговец: Merdan'), findsOneWidget);
      expect(find.text('Оплат ещё не было'), findsOneWidget);

      // Three months of "Старт": the sum is suggested from the price.
      await tapText(tester, 'Принять оплату');
      await tester.tap(find.byTooltip('+1'));
      await tester.tap(find.byTooltip('+1'));
      await tester.pumpAndSettle();
      expect(find.text('3 мес.'), findsOneWidget);
      expect(find.widgetWithText(TextField, '300'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Заметка (необязательно)'), 'Наличными на рынке');
      await tester.tap(button('Перевод'));
      await tester.pumpAndSettle();
      await tester.tap(button('Сохранить'));
      await tester.pumpAndSettle();

      expect(find.text('Оплата записана'), findsOneWidget);
      final paid = server.payments['s-1']!.single;
      expect(paid, containsPair('planId', 'start'));
      expect(paid, containsPair('months', 3));
      expect(paid, containsPair('amount', 300));
      expect(paid, containsPair('method', 'transfer'));
      expect(paid, containsPair('note', 'Наличными на рынке'));
      expect(find.text('300 TMT · 3 мес.'), findsOneWidget);
      expect(find.text('Оплачен'), findsOneWidget);

      // A mistake: the latest payment is cancelled after a question, and the period goes back.
      await tapText(tester, 'Отменить оплату');
      expect(find.text('Отменить эту оплату?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Отменить оплату'));
      await tester.pumpAndSettle();
      expect(server.paths, contains('DELETE /admin/shops/s-1/payments/${paid['id']}'));
      expect(find.text('Отменена'), findsOneWidget);
      expect(find.text('Скоро конец оплаты'), findsOneWidget);
    });

    testWidgets('a chat complaint shows only its piece of the chat; blocking the person needs a yes', (tester) async {
      final server = await openOwnerPanel(tester, setUp: (s) => s.ownerReports.add(chatComplaint()));
      await tester.tap(panelTab('Жалобы'));
      await tester.pumpAndSettle();
      expect(find.text('Ak Ýol — Aýna'), findsOneWidget);
      // The list says what and from whom, never the messages themselves.
      expect(find.text('Грубое слово'), findsNothing);

      await tapText(tester, 'Ak Ýol — Aýna');
      expect(find.textContaining('Видно только сообщение из жалобы и 20 вокруг него'), findsOneWidget);
      expect(find.text('Грубое слово'), findsOneWidget);
      expect(find.text('Пожалуйста, вежливо'), findsOneWidget);
      expect(find.byIcon(Icons.flag_rounded), findsOneWidget);

      // The decision is under the piece of the chat: scroll down to it.
      await tester.scrollUntilVisible(
        find.text('Заблокировать пользователя'),
        200,
        scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).last,
      );
      await tester.enterText(find.byType(TextField), 'Оскорбления в чате');
      await tapText(tester, 'Заблокировать пользователя');
      expect(find.text('Заблокировать Aýna?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Заблокировать пользователя'));
      await tester.pumpAndSettle();

      expect(server.resolutions, [
        {'id': 'r-1', 'action': 'block_user', 'note': 'Оскорбления в чате'},
      ]);
      // Back in the list: nothing waits any more.
      expect(find.text('Новых жалоб нет'), findsOneWidget);
    });

    testWidgets('the IP log of a person: address with port and time, copied in one tap for the police', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      final server = await openOwnerPanel(
        tester,
        setUp: (s) => s.ipEvents['u2'] = [
          {
            'kind': 'order',
            'ip': '203.0.113.7',
            'port': 54321,
            'device': 'Bazar TM 0.8.0',
            'note': '№ 1042',
            'at': '2026-12-01T09:15:00.000Z',
          },
          {'kind': 'login', 'ip': '203.0.113.7', 'port': null, 'device': '', 'note': '', 'at': '2026-12-01T09:00:00.000Z'},
        ],
      );
      await tester.ensureVisible(panelTab('Ещё'));
      await tester.pumpAndSettle();
      await tester.tap(panelTab('Ещё'));
      await tester.pumpAndSettle();
      await tapText(tester, 'Пользователи');
      // Only people other than the owner have the menu.
      await tester.tap(find.byType(PopupMenuButton<int>));
      await tester.pumpAndSettle();
      await tapText(tester, 'IP-адреса и входы');

      expect(server.ipViews, 1);
      expect(find.textContaining('Передавайте только по официальному запросу полиции'), findsOneWidget);
      expect(find.text('Заказ'), findsOneWidget);
      expect(find.text('203.0.113.7:54321'), findsOneWidget);
      expect(find.text('№ 1042'), findsOneWidget);
      // No port recorded (an old app or a direct call): the address alone, nothing made up.
      expect(find.text('Вход по паролю'), findsOneWidget);
      expect(find.text('203.0.113.7'), findsOneWidget);

      await tester.tap(button('Скопировать всё'));
      await tester.pumpAndSettle();
      expect(copied, startsWith('Merdan · '));
      expect(copied, contains('Заказ  203.0.113.7:54321  № 1042'));
      expect(copied, contains('Вход по паролю  203.0.113.7'));
      expect(find.text('Скопировано'), findsOneWidget);
    });

    testWidgets('banners: the owner sees where each leads, a broken link, and switches one off', (tester) async {
      final server = await openOwnerPanel(
        tester,
        setUp: (s) => s.banners.addAll([
          {
            'id': 'b-1',
            'imageUrl': '/bazar-media/banners/1.webp',
            'thumbUrl': '/bazar-media/banners/1_t.webp',
            'width': 1200,
            'height': 600,
            'linkType': 'shop',
            'linkId': 's-1',
            'title': 'Скидки недели',
            'sort': 10,
            'isActive': true,
            'linkWorks': false,
            'shopName': 'Ak Ýol',
          },
        ]),
      );
      await tester.ensureVisible(panelTab('Ещё'));
      await tester.pumpAndSettle();
      await tester.tap(panelTab('Ещё'));
      await tester.pumpAndSettle();
      await tapText(tester, 'Баннеры на главной');
      expect(find.text('Скидки недели'), findsOneWidget);
      expect(find.text('В магазин: Ak Ýol'), findsOneWidget);
      expect(find.text('Магазин или категория скрыты — покупатели этот баннер не видят'), findsOneWidget);

      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(server.banners.single['isActive'], isFalse);
      expect(find.text('Выключен'), findsOneWidget);
    });
  });

  group('seller', () {
    testWidgets('sees the red warning in the grace days, the plan limit and why a product was hidden', (tester) async {
      final server = FakeServer()..addUser(sellerPhone, password, name: 'Merdan', role: 'seller');
      server.paidFor(sellerPhone, -1);
      server.plans.first['productLimit'] = 2;
      server.addProduct(sellerPhone, 'Чехол', photos: 1);
      server.addProduct(sellerPhone, 'Часы', photos: 1, visible: false)['moderation'] = {'reason': 'prohibited'};
      final auth = server.auth();
      await tester.runAsync(() => auth.login(phone: sellerPhone, password: password));
      await pumpApp(tester, prefs: {'locale': 'ru'}, auth: auth);
      await tester.tap(find.text('Профиль'));
      await tester.pumpAndSettle();
      await tapText(tester, 'Панель торговца');

      // The plaque over every tab, and the card in the overview.
      expect(find.text('Подписка закончилась'), findsWidgets);
      expect(find.text('Через 2 дня магазин скроется из каталога. Оплатите подписку владельцу площадки.'), findsOneWidget);

      await tester.tap(panelTab('Товары'));
      await tester.pumpAndSettle();
      expect(find.text('Товаров: 2 из 2 · Тариф «Пробный»'), findsOneWidget);
      expect(find.text('Достигнут лимит тарифа. Чтобы добавить ещё товары, перейдите на тариф выше.'), findsOneWidget);
      expect(tester.widget<ButtonStyleButton>(button('Добавить товар')).onPressed, isNull);
      expect(find.text('Скрыт владельцем площадки'), findsOneWidget);
      expect(find.text('Причина: Запрещённый товар'), findsOneWidget);
    });

    testWidgets('sees the tariffs and how to pay', (tester) async {
      final server = FakeServer()..addUser(sellerPhone, password, name: 'Merdan', role: 'seller');
      server.plans[1]['price'] = 120;
      final auth = server.auth();
      await tester.runAsync(() => auth.login(phone: sellerPhone, password: password));
      await pumpApp(tester, prefs: {'locale': 'ru'}, auth: auth);
      await tester.tap(find.text('Профиль'));
      await tester.pumpAndSettle();
      await tapText(tester, 'Панель торговца');
      await tapText(tester, 'Тарифы и цены');
      expect(find.text('120 TMT в месяц'), findsOneWidget);
      expect(find.text('350 TMT в месяц'), findsOneWidget);
      expect(find.textContaining('Оплата — лично владельцу площадки'), findsWidgets);
    });
  });

  group('buyer', () {
    testWidgets('the home screen shows the owner\'s banner, and it opens the shop', (tester) async {
      final server = FakeServer()..addUser(sellerPhone, password, name: 'Merdan', role: 'seller');
      server.addProduct(sellerPhone, 'Чехол', photos: 1);
      server.banners.add({
        'id': 'b-1',
        'imageUrl': '/bazar-media/banners/1.webp',
        'thumbUrl': '/bazar-media/banners/1_t.webp',
        'width': 1200,
        'height': 600,
        'linkType': 'shop',
        'linkId': 's-1',
        'title': 'Скидки недели',
        'sort': 10,
        'isActive': true,
      });
      await pumpApp(tester, prefs: {'locale': 'ru'}, auth: server.auth());
      // The app's own banners make way for the owner's.
      expect(find.bySemanticsLabel('Скидки недели'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Скидки недели'));
      await tester.pumpAndSettle();
      expect(server.paths, contains('GET /catalog/shops/s-1'));
      expect(find.text(shopName), findsWidgets);
    });
  });

  group('payment reminders without Google', () {
    test('the background check reminds a seller once a day, and once after the shop was hidden', () async {
      final server = FakeServer()..addUser(sellerPhone, password, name: 'Merdan', role: 'seller');
      final auth = server.auth();
      await auth.login(phone: sellerPhone, password: password);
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

      server.paidFor(sellerPhone, 3);
      await check();
      expect(shown, ['3 seller: Подписка закончится через 3 дня — оплатите, чтобы магазин оставался в каталоге']);
      await check();
      expect(shown, hasLength(1));

      server.paidFor(sellerPhone, -10);
      await prefs.setString('locale', 'tk');
      await check();
      expect(shown.last, '3 seller: Dükan katalogdan gizlendi — abunany töläň');
      await check();
      expect(shown, hasLength(2));
    });
  });

  test('the payment form counts calendar months like the server', () {
    expect(addMonths(DateTime(2026, 1, 31), 1), DateTime(2026, 2, 28));
    expect(addMonths(DateTime(2028, 1, 31), 1), DateTime(2028, 2, 29));
    expect(addMonths(DateTime(2026, 11, 30), 3), DateTime(2027, 2, 28));
    expect(addMonths(DateTime(2026, 5, 15), 12), DateTime(2027, 5, 15));
  });
}
