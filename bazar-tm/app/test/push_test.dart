import 'package:bazar_tm/core/push/background_check.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_server.dart';

const seller = '+99365100001';
const buyer = '+99365100009';
const password = 'Bazar-2026';

/// The background check of phones without Google services: counts only, a notification only for
/// news, in the person's language, and silence after signing out.
void main() {
  test('tells about new messages and orders once, in the chosen language, and stops after sign-out', () async {
    final server = FakeServer()
      ..addUser(seller, password, name: 'Merdan', role: 'seller')
      ..addUser(buyer, password, name: 'Aýna');
    final auth = server.auth();
    await auth.login(phone: seller, password: password);
    final key = (await auth.api.put('/devices/current', {'platform': 'android'}))['pollToken'] as String;
    String? stored = key;

    SharedPreferences.setMockInitialValues({'locale': 'ru'});
    final prefs = await SharedPreferences.getInstance();
    final shown = <String>[];
    Future<void> check() => runBackgroundCheck(
      baseUrl: FakeServer.baseUrl,
      client: server.client,
      prefs: prefs,
      readToken: () async => stored,
      forgetToken: () async => stored = null,
      notify: (id, body, payload) async => shown.add('$id $payload: $body'),
    );

    await check();
    expect(shown, isEmpty);

    final chat = server.openChat(buyer, seller);
    server.postMessage(chat, buyer, text: 'Здравствуйте');
    await check();
    expect(shown, ['1 chats: Новые сообщения в чатах: 1']);

    // Nothing new: no second notification.
    await check();
    expect(shown, hasLength(1));

    // The app read the chat meanwhile (and wrote down the counts), then a new message came, in Turkmen.
    server.readAs(chat, seller, 1);
    await prefs.setInt(lastChatsKey, 0);
    await prefs.setString('locale', 'tk');
    server.postMessage(chat, buyer, text: 'Salam');
    await check();
    expect(shown.last, '1 chats: Täze hatly söhbetler: 1');

    // Signed out on the server: the key stops working and the phone forgets it.
    server.devices.clear();
    await check();
    expect(stored, isNull);
    final before = shown.length;
    await check();
    expect(shown, hasLength(before));
  });
}
