import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

/// Where the phone keeps its background-check key (a separate key that only counts news).
const pollTokenKey = 'bazar_poll_token';

/// The counts seen last: a notification only when there is more than before.
const lastChatsKey = 'bg_chats';
const lastOrdersKey = 'bg_orders';

const backgroundTask = 'bazar-check';
const notificationChannelId = 'bazar_main';
const notificationIcon = 'ic_stat_bazar';

/// Runs in the background on phones without Google services (the owner's choice: push through
/// Firebase where it works, and this check everywhere else). Android wakes the app about every
/// 15 minutes when there is a network; the app asks the server only "how many conversations are
/// unread, how many orders wait" — no texts, no names — and shows a notification if it grew.
@pragma('vm:entry-point')
void backgroundCheckDispatcher() {
  Workmanager().executeTask((task, input) async {
    WidgetsFlutterBinding.ensureInitialized();
    const storage = FlutterSecureStorage();
    final notes = FlutterLocalNotificationsPlugin();
    await notes.initialize(settings: const InitializationSettings(android: AndroidInitializationSettings(notificationIcon)));
    final client = http.Client();
    try {
      await runBackgroundCheck(
        baseUrl: const String.fromEnvironment('API_BASE_URL'),
        client: client,
        prefs: await SharedPreferences.getInstance(),
        readToken: () => storage.read(key: pollTokenKey),
        forgetToken: () => storage.delete(key: pollTokenKey),
        notify: (id, body, payload) => notes.show(
          id: id,
          title: 'Bazar TM',
          body: body,
          payload: payload,
          notificationDetails: const NotificationDetails(
            android: AndroidNotificationDetails(
              notificationChannelId,
              'Bazar TM',
              importance: Importance.high,
              priority: Priority.high,
              icon: notificationIcon,
            ),
          ),
        ),
      );
    } catch (_) {
      // No network or a server hiccup: the next check comes in about 15 minutes.
    } finally {
      client.close();
    }
    return true;
  });
}

/// One background check. Kept apart from the plugins so tests can run it.
Future<void> runBackgroundCheck({
  required String baseUrl,
  required http.Client client,
  required SharedPreferences prefs,
  required Future<String?> Function() readToken,
  required Future<void> Function() forgetToken,
  required Future<void> Function(int id, String body, String payload) notify,
}) async {
  if (baseUrl.isEmpty) return;
  final token = await readToken();
  if (token == null) return;
  final res = await client
      .get(Uri.parse('$baseUrl/devices/poll'), headers: {'Authorization': 'Device $token', 'Accept': 'application/json'})
      .timeout(const Duration(seconds: 20));
  if (res.statusCode == 401) {
    // Signed out or blocked: this phone stops asking.
    await forgetToken();
    return;
  }
  if (res.statusCode != 200) return;
  final counts = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
  final chats = (counts['chats'] as num).toInt();
  final orders = (counts['orders'] as num).toInt();
  await prefs.reload();
  final tk = prefs.getString('locale') == 'tk';
  if (chats > (prefs.getInt(lastChatsKey) ?? 0)) {
    await notify(1, tk ? 'Täze hatly söhbetler: $chats' : 'Новые сообщения в чатах: $chats', 'chats');
  }
  if (orders > (prefs.getInt(lastOrdersKey) ?? 0)) {
    await notify(2, tk ? 'Jogap garaşýan sargytlar: $orders' : 'Заказы ждут ответа: $orders', 'orders');
  }
  await prefs.setInt(lastChatsKey, chats);
  await prefs.setInt(lastOrdersKey, orders);
}
