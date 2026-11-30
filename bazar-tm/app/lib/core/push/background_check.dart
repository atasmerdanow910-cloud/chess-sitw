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

/// The paying reminder shown last (state, days left, end): one a day at most, one after hiding.
const lastSubscriptionKey = 'bg_subscription';

/// The platform owner's new messages counted last time.
const lastAnnouncementsKey = 'bg_announcements';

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

  // The platform owner's messages (day 8): only when there are more new ones than last time.
  final news = (counts['announcements'] as num?)?.toInt() ?? 0;
  if (news > (prefs.getInt(lastAnnouncementsKey) ?? 0)) {
    await notify(4, tk ? 'Meýdançanyň täze habary bar' : 'Новое сообщение от площадки', 'announcements');
  }
  await prefs.setInt(lastAnnouncementsKey, news);

  // Sellers: paying needs attention (the server reminds by push where Google works).
  final sub = counts['subscription'] as Map<String, dynamic>?;
  if (sub != null) {
    final state = sub['state'] as String;
    final days = (sub['daysLeft'] as num?)?.toInt() ?? 0;
    // A new key each day for the countdown; one for the whole hidden time.
    final key = state == 'expired' ? 'expired:${sub['paidUntil']}' : '$state:$days:${sub['paidUntil']}';
    if (prefs.getString(lastSubscriptionKey) != key) {
      final text = switch (state) {
        'ending' =>
          tk
              ? 'Abuna $days günden gutarýar — dükan katalogda galar ýaly töläň'
              : 'Подписка закончится через ${_ruDays(days)} — оплатите, чтобы магазин оставался в каталоге',
        'grace' =>
          tk
              ? 'Abuna gutardy: dükan $days günden katalogdan gizlener'
              : 'Подписка закончилась: через ${_ruDays(days)} магазин скроется из каталога',
        _ => tk ? 'Dükan katalogdan gizlendi — abunany töläň' : 'Магазин скрыт из каталога — оплатите подписку',
      };
      await notify(3, text, 'seller');
      await prefs.setString(lastSubscriptionKey, key);
    }
  }
}

/// "1 день", "2 дня", "5 дней" (the background check has no app texts to hand).
String _ruDays(int n) {
  final tens = n % 100;
  final ones = n % 10;
  if (tens >= 11 && tens <= 14) return '$n дней';
  if (ones == 1) return '$n день';
  if (ones >= 2 && ones <= 4) return '$n дня';
  return '$n дней';
}
