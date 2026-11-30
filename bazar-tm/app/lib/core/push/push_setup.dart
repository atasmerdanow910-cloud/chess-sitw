import 'dart:async';
import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import '../api/api_client.dart';
import 'background_check.dart';

/// Push notifications on Android (the owner's choice, both ways):
///
/// 1. Firebase, where Google services work: the app asks our server for the public Firebase
///    settings (GET /config/push), starts Firebase with them, and registers its token
///    (PUT /devices/current). Notifications then arrive even when the app is closed. The
///    settings are also saved for the native start-up (BazarApplication.kt), so a notification
///    is shown when Android wakes the app just for it.
/// 2. Everywhere else (no Google services, Google blocked, push not set up yet): a background
///    check about every 15 minutes with a key that only reads counts.
///
/// Push is a bonus: any failure here leaves the app working as before.
class PushSetup {
  PushSetup({required this.api, required this.prefs, FlutterSecureStorage? secure}) : _secure = secure ?? const FlutterSecureStorage();

  final ApiClient api;
  final SharedPreferences prefs;
  final FlutterSecureStorage _secure;

  /// The saved Firebase settings (read by android/app/src/main/kotlin/…/BazarApplication.kt).
  static const configKey = 'push_config_v1';

  static const _channel = AndroidNotificationChannel(
    notificationChannelId,
    'Bazar TM',
    description: 'Сообщения в чатах и заказы · Söhbetlerdäki hatlar we sargytlar',
    importance: Importance.high,
  );

  /// Called with the notification's data on a tap: {type: chat, conversationId} or {type: order, orderId, as}.
  void Function(Map<String, String> data)? onOpen;

  /// True when the person did not allow notifications (the chats list then shows a hint).
  final ValueNotifier<bool> blocked = ValueNotifier(false);

  final _local = FlutterLocalNotificationsPlugin();
  bool _localReady = false;
  StreamSubscription<String>? _tokenRefresh;
  StreamSubscription<RemoteMessage>? _opened;

  /// After signing in (or at start with a saved session).
  Future<void> start() async {
    try {
      await _initLocal();
      final android = _local.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      final allowed = await android?.requestNotificationsPermission() ?? true;
      blocked.value = !allowed;

      final config = await _fetchConfig();
      final token = config == null ? null : await _firebaseToken(config);
      await _register(token);
      if (token != null) {
        await Workmanager().cancelByUniqueName(backgroundTask);
      } else {
        await Workmanager().initialize(backgroundCheckDispatcher);
        await Workmanager().registerPeriodicTask(
          backgroundTask,
          backgroundTask,
          frequency: const Duration(minutes: 15),
          constraints: Constraints(networkType: NetworkType.connected),
          existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
        );
      }
    } catch (e) {
      debugPrint('Push setup skipped: $e');
    }
  }

  /// Asks again (from the hint in the chats list).
  Future<void> askAgain() async {
    final android = _local.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    blocked.value = !(await android?.requestNotificationsPermission() ?? true);
  }

  /// Signed out: no more pushes or checks for the old account on this phone. The server already
  /// ignores the device once its session ended; the token is dropped here too.
  Future<void> stop() async {
    try {
      await _secure.delete(key: pollTokenKey);
      await prefs.remove(lastChatsKey);
      await prefs.remove(lastOrdersKey);
      await prefs.remove(lastSubscriptionKey);
      await prefs.remove(lastAnnouncementsKey);
      await Workmanager().cancelByUniqueName(backgroundTask);
      // ignore: deprecated_member_use
      if (Firebase.apps.isNotEmpty) await FirebaseMessaging.instance.deleteToken();
    } catch (_) {
      // Nothing to stop.
    }
  }

  /// The app shows these counts itself: the background check then only tells about newer ones.
  Future<void> rememberCounts({required int chats, required int orders}) async {
    await prefs.setInt(lastChatsKey, chats);
    await prefs.setInt(lastOrdersKey, orders);
  }

  Future<void> _initLocal() async {
    if (_localReady) return;
    await _local.initialize(
      settings: const InitializationSettings(android: AndroidInitializationSettings(notificationIcon)),
      onDidReceiveNotificationResponse: (r) => _openPayload(r.payload),
    );
    await _local.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.createNotificationChannel(_channel);
    _localReady = true;
    final launch = await _local.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp ?? false) _openPayload(launch!.notificationResponse?.payload);
  }

  void _openPayload(String? payload) {
    if (const {'chats', 'orders', 'seller', 'announcements'}.contains(payload)) onOpen?.call({'type': payload!});
  }

  Future<Map<String, dynamic>?> _fetchConfig() async {
    try {
      final firebase = (await api.get('/config/push'))['firebase'] as Map<String, dynamic>?;
      if (firebase == null) {
        await prefs.remove(configKey);
      } else {
        await prefs.setString(configKey, jsonEncode(firebase));
      }
      return firebase;
    } on ApiException {
      // Offline: the last saved settings still work.
      final saved = prefs.getString(configKey);
      return saved == null ? null : jsonDecode(saved) as Map<String, dynamic>;
    }
  }

  /// The phone's Firebase token, or null without Google services.
  Future<String?> _firebaseToken(Map<String, dynamic> c) async {
    try {
      try {
        // Already started natively from the saved settings (BazarApplication.kt).
        await Firebase.initializeApp();
      } catch (_) {
        await Firebase.initializeApp(
          options: FirebaseOptions(
            apiKey: c['apiKey'] as String,
            appId: c['appId'] as String,
            messagingSenderId: c['senderId'] as String,
            projectId: c['projectId'] as String,
          ),
        );
      }
      final messaging = FirebaseMessaging.instance;
      // The registration token is what the server's HTTP v1 sender targets (message.token).
      // firebase_messaging 17 marks it deprecated in favour of installation ids; it still works,
      // and switching needs the server to send to installation ids too — a later change.
      // ignore: deprecated_member_use
      final token = await messaging.getToken().timeout(const Duration(seconds: 20));
      // ignore: deprecated_member_use
      _tokenRefresh ??= messaging.onTokenRefresh.listen((fresh) => unawaited(_register(fresh).catchError((Object _) {})));
      _opened ??= FirebaseMessaging.onMessageOpenedApp.listen((m) => onOpen?.call({for (final e in m.data.entries) e.key: '${e.value}'}));
      final initial = await messaging.getInitialMessage();
      if (initial != null) onOpen?.call({for (final e in initial.data.entries) e.key: '${e.value}'});
      return token;
    } catch (e) {
      debugPrint('Firebase is not available on this phone: $e');
      return null;
    }
  }

  Future<void> _register(String? pushToken) async {
    final res = await api.put('/devices/current', {'platform': 'android', 'pushToken': ?pushToken});
    await _secure.write(key: pollTokenKey, value: res['pollToken'] as String);
  }
}
