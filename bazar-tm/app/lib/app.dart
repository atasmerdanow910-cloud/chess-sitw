import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'app_scope.dart';
import 'core/l10n/turkmen_fallback.dart';
import 'core/platform/device_files.dart';
import 'core/push/push_setup.dart';
import 'core/settings/app_settings.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/tokens.dart';
import 'data/announcements.dart';
import 'data/auth_store.dart';
import 'data/catalog.dart';
import 'data/chat_hub.dart';
import 'data/chat_outbox.dart';
import 'data/chat_remote.dart';
import 'data/chat_socket.dart';
import 'data/orders_remote.dart';
import 'data/seller_remote.dart';
import 'data/stores.dart';
import 'features/chat/chat_media.dart';
import 'features/chat/remote_chat_screen.dart' show openThread;
import 'features/orders/remote_orders.dart' show openRemoteOrder;
import 'features/onboarding/language_screen.dart';
import 'features/seller/seller_panel_screen.dart';
import 'features/announcements/announcements_screen.dart';
import 'features/shop/shop_link_opener.dart';
import 'features/shell/root_shell.dart';
import 'l10n/app_localizations.dart';

/// Root widget: creates the stores once, then rebuilds MaterialApp when language or theme change.
class BazarApp extends StatefulWidget {
  const BazarApp({super.key, required this.settings, required this.auth, this.push});

  final AppSettings settings;
  final AuthStore auth;

  /// Push notifications; null in the browser preview, the demo build and tests.
  final PushSetup? push;

  @override
  State<BazarApp> createState() => _BazarAppState();
}

class _BazarAppState extends State<BazarApp> {
  static final _light = buildAppTheme(Brightness.light);
  static final _dark = buildAppTheme(Brightness.dark);

  late final SellerRemoteStore _sellerRemote = SellerRemoteStore(widget.auth.api);
  late final ProductStore _products = ProductStore();
  late final CatalogSource _catalog = widget.auth.serverConnected ? RemoteCatalog(widget.auth.api) : DemoCatalog(_products);
  late final CartStore _cart = CartStore(prefs: widget.settings.prefs);
  late final OrdersApi _ordersApi = OrdersApi(widget.auth.api);
  late final SellerOrdersWatch _sellerOrders = SellerOrdersWatch(_ordersApi)..onNewOrders = _announceNewOrders;
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  final _navigator = GlobalKey<NavigatorState>();
  late final AppLifecycleListener _lifecycle;
  late final FavoritesStore _favorites = FavoritesStore(api: widget.auth.api, signedIn: () => widget.auth.signedIn);
  late final OrdersStore _orders = OrdersStore();
  late final ChatStore _chats = ChatStore();
  late final DeviceFiles _files = DeviceFiles();
  late final VoicePlayback _voice = VoicePlayback();
  late final ChatApi _chatApi = ChatApi(widget.auth.api);
  late final ChatHub _chatHub =
      ChatHub(
          api: _chatApi,
          socket: ChatSocket(uri: widget.auth.api.socketUri, token: () => widget.auth.api.accessToken, refresh: widget.auth.refreshAccess),
          outbox: ChatOutbox(api: _chatApi, files: _files, prefs: widget.settings.prefs),
        )
        ..onOrderEvent = _onOrderEvent
        ..onAnnouncement = _announcementsChanged;
  late final AnnouncementsStore _announcements = AnnouncementsStore(widget.auth.api);
  late final SellerStore _seller = SellerStore(_products);
  final ValueNotifier<int> _tab = ValueNotifier(0);
  final ValueNotifier<CatalogRequest?> _catalogRequest = ValueNotifier(null);

  @override
  void initState() {
    super.initState();
    widget.auth.restore().catchError((Object _) {});
    widget.auth.addListener(_onAuthChange);
    // The server keeps the user's language for messages and notifications.
    widget.settings.addListener(_syncLocale);
    _lifecycle = AppLifecycleListener(
      // Back on screen: check for new orders at once; in the background: no requests at all.
      onResume: () {
        if (_sellerId != null && widget.auth.serverConnected) _sellerOrders.start();
        _chatHub.resume();
        if (_userId != null) _announcements.refresh();
      },
      onHide: () {
        _sellerOrders.pause();
        _chatHub.pause();
      },
    );
    widget.push?.onOpen = _openFromNotification;
    // The background check (phones without Google) then tells only about news the app has not shown.
    _chatHub.addListener(_rememberCounts);
    _sellerOrders.addListener(_rememberCounts);
    _onAuthChange();
  }

  int? _chatsShown;
  int? _ordersShown;
  void _rememberCounts() {
    final chats = _chatHub.unreadConversations;
    final orders = _sellerOrders.waiting;
    if (chats == _chatsShown && orders == _ordersShown) return;
    _chatsShown = chats;
    _ordersShown = orders;
    widget.push?.rememberCounts(chats: chats, orders: orders);
  }

  /// A tapped notification opens what it is about.
  Future<void> _openFromNotification(Map<String, String> data) async {
    final context = _navigator.currentContext;
    if (context == null || !widget.auth.signedIn) return;
    switch (data['type']) {
      case 'chat':
        final id = data['conversationId'];
        if (id == null) return;
        try {
          final thread = await _chatApi.get(id);
          final ctx = _navigator.currentContext;
          if (ctx != null && ctx.mounted) await openThread(ctx, thread);
        } catch (_) {
          _tab.value = 3;
        }
      case 'chats':
        _navigator.currentState?.popUntil((route) => route.isFirst);
        _tab.value = 3;
      case 'order':
        final id = data['orderId'];
        if (id != null) await openRemoteOrder(context, id, forShop: data['as'] == 'shop');
      case 'orders':
        await _navigator.currentState?.push(MaterialPageRoute<void>(builder: (_) => const SellerPanelScreen(initialTab: 2)));
      // Payment reminders and a product hidden by the owner: the seller panel shows the details on top.
      case 'seller':
        if (widget.auth.user?.role == UserRole.seller) {
          await _navigator.currentState?.push(MaterialPageRoute<void>(builder: (_) => const SellerPanelScreen()));
        }
      case 'reviews':
        if (widget.auth.user?.role == UserRole.seller) {
          await _navigator.currentState?.push(MaterialPageRoute<void>(builder: (_) => const SellerPanelScreen(initialTab: 3)));
        }
      case 'announcements':
        await _navigator.currentState?.push(MaterialPageRoute<void>(builder: (_) => const AnnouncementsScreen()));
    }
  }

  /// A new order arrived while the app is open: say so, with a button to the shop's orders.
  void _announceNewOrders(int added) {
    final context = _navigator.currentContext;
    if (context == null) return;
    final l = AppLocalizations.of(context);
    _messenger.currentState
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(l.newOrdersNotice(added)),
          duration: const Duration(seconds: 8),
          action: SnackBarAction(
            label: l.openAction,
            onPressed: () => _navigator.currentState?.push(MaterialPageRoute<void>(builder: (_) => const SellerPanelScreen(initialTab: 2))),
          ),
        ),
      );
  }

  /// The server tells about orders over the chat connection: the shop's badge updates at once.
  /// The owner sent a message to sellers or buyers: count it if it is for this user's group.
  void _announcementsChanged(String audience) {
    final role = widget.auth.user?.role;
    if (role == UserRole.owner || (audience == 'sellers') == (role == UserRole.seller)) _announcements.refresh();
  }

  void _onOrderEvent(Map<String, dynamic> event) {
    if (event['t'] == 'orders' && _sellerId != null) _sellerOrders.refresh();
  }

  /// Another account (or none) must not see the previous person's data.
  String? _sellerId;
  String? _userId;
  void _onAuthChange() {
    final user = widget.auth.user;
    final sellerId = user?.role == UserRole.seller ? user!.id : null;
    if (sellerId != _sellerId) {
      _sellerId = sellerId;
      _sellerRemote.clear();
      // A shop on the server learns about new orders; anyone else does not ask.
      sellerId != null && widget.auth.serverConnected ? _sellerOrders.start() : _sellerOrders.stop();
    }
    if (user?.id != _userId) {
      _userId = user?.id;
      // Chats follow the account: a new person starts with their own list and an empty outbox.
      if (widget.auth.serverConnected) {
        if (user == null) {
          _chatHub.stop();
          widget.push?.stop();
          _announcements.clear();
        } else {
          _chatHub.start(user.id);
          widget.push?.start();
          _announcements.refresh();
        }
      }
      _favorites.clear();
      // Saved products follow the account: fill in the hearts after signing in.
      if (user != null) _favorites.sync().catchError((Object _) {});
    }
  }

  void _syncLocale() {
    final locale = widget.settings.locale;
    if (locale != null) widget.auth.updateLocale(locale.languageCode);
  }

  @override
  void dispose() {
    widget.settings.removeListener(_syncLocale);
    widget.auth.removeListener(_onAuthChange);
    _chatHub.removeListener(_rememberCounts);
    _sellerOrders.removeListener(_rememberCounts);
    _lifecycle.dispose();
    _chatHub.socket.dispose();
    _chatHub.outbox.dispose();
    for (final n in <ChangeNotifier>[
      _sellerRemote,
      _products,
      _cart,
      _favorites,
      _orders,
      _chats,
      _chatHub,
      _voice,
      _tab,
      _catalogRequest,
      _sellerOrders,
      _announcements,
    ]) {
      n.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = widget.settings;
    return AppScope(
      settings: settings,
      auth: widget.auth,
      sellerRemote: _sellerRemote,
      announcements: _announcements,
      catalog: _catalog,
      ordersApi: _ordersApi,
      sellerOrders: _sellerOrders,
      products: _products,
      cart: _cart,
      favorites: _favorites,
      orders: _orders,
      chats: _chats,
      chatHub: _chatHub,
      files: _files,
      voice: _voice,
      push: widget.push,
      seller: _seller,
      tab: _tab,
      catalogRequest: _catalogRequest,
      child: ListenableBuilder(
        listenable: settings,
        builder: (context, _) => MaterialApp(
          debugShowCheckedModeBanner: false,
          navigatorKey: _navigator,
          scaffoldMessengerKey: _messenger,
          onGenerateTitle: (context) => AppLocalizations.of(context).appName,
          theme: _light,
          darkTheme: _dark,
          themeMode: settings.themeMode,
          themeAnimationDuration: AppMotion.normal,
          locale: settings.locale,
          supportedLocales: AppSettings.supportedLocales,
          localizationsDelegates: const [AppLocalizations.delegate, ...GlobalMaterialLocalizations.delegates, ...turkmenFallbackDelegates],
          scrollBehavior: const _AppScrollBehavior(),
          // The first screen comes from onGenerateInitialRoutes: a shop's link or QR code
          // (/s/<code>) opens that shop over it.
          onGenerateRoute: (route) {
            if (route.name == Navigator.defaultRouteName) {
              return MaterialPageRoute<void>(settings: route, builder: (_) => const _Gate());
            }
            final code = shopCodeOf(route.name);
            return code == null
                ? null
                : MaterialPageRoute<void>(
                    settings: route,
                    builder: (_) => ShopLinkOpener(code: code),
                  );
          },
          onGenerateInitialRoutes: (initial) {
            final code = shopCodeOf(initial);
            return [
              MaterialPageRoute<void>(
                settings: const RouteSettings(name: Navigator.defaultRouteName),
                builder: (_) => const _Gate(),
              ),
              if (code != null)
                MaterialPageRoute<void>(
                  settings: RouteSettings(name: initial),
                  builder: (_) => ShopLinkOpener(code: code),
                ),
            ];
          },
        ),
      ),
    );
  }
}

/// Shows the language picker on the very first launch, then the main frame.
class _Gate extends StatelessWidget {
  const _Gate();

  @override
  Widget build(BuildContext context) {
    final settings = context.app.settings;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => AnimatedSwitcher(
        duration: AppMotion.of(context, AppMotion.slow),
        switchInCurve: AppMotion.easeOut,
        child: settings.hasChosenLanguage ? const RootShell() : const LanguageScreen(),
      ),
    );
  }
}

/// Lets mouse and trackpad drag horizontal lists too (web build, desktop testing).
class _AppScrollBehavior extends MaterialScrollBehavior {
  const _AppScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {...super.dragDevices, PointerDeviceKind.mouse, PointerDeviceKind.trackpad};
}
