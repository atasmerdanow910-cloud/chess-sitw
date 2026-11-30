import 'package:material_ui/material_ui.dart';

import 'core/platform/device_files.dart';
import 'core/push/push_setup.dart';
import 'core/settings/app_settings.dart';
import 'core/theme/tokens.dart';
import 'data/announcements.dart';
import 'data/auth_store.dart';
import 'data/catalog.dart';
import 'data/chat_hub.dart';
import 'data/orders_remote.dart';
import 'data/seller_remote.dart';
import 'data/stores.dart';
import 'features/chat/chat_media.dart';
import 'l10n/app_localizations.dart';

/// A request from another screen to open the catalog in a certain state
/// (a category from the home screen, the shops list, or the search field).
class CatalogRequest {
  const CatalogRequest({this.categoryId, this.shops = false, this.focusSearch = false});

  final String? categoryId;
  final bool shops;
  final bool focusSearch;
}

/// Hands the app-wide stores to every screen. Screens listen to the store they need
/// with [ListenableBuilder], so only the affected widgets rebuild.
class AppScope extends InheritedWidget {
  const AppScope({
    super.key,
    required this.settings,
    required this.auth,
    required this.sellerRemote,
    required this.announcements,
    required this.catalog,
    required this.ordersApi,
    required this.sellerOrders,
    required this.products,
    required this.cart,
    required this.favorites,
    required this.orders,
    required this.chats,
    required this.chatHub,
    required this.files,
    required this.voice,
    this.push,
    required this.seller,
    required this.tab,
    required this.catalogRequest,
    required super.child,
  });

  final AppSettings settings;
  final AuthStore auth;

  /// The seller panel's data on the server (only for a signed-in seller).
  final SellerRemoteStore sellerRemote;

  /// "Сообщения площадки": the owner's messages and how many are new.
  final AnnouncementsStore announcements;

  /// The buyer's catalog: from the server, or demo data when the app has no server.
  final CatalogSource catalog;

  /// Orders on the server (buyer's and shop's) and the shop's count of new orders.
  final OrdersApi ordersApi;
  final SellerOrdersWatch sellerOrders;
  final ProductStore products;
  final CartStore cart;
  final FavoritesStore favorites;
  final OrdersStore orders;

  /// Demo chats (the build without a server).
  final ChatStore chats;

  /// Chats on the server: list, unread counters, real time, messages waiting to be sent.
  final ChatHub chatHub;

  /// Files of messages waiting to be sent (kept on the phone).
  final DeviceFiles files;

  /// One voice message plays at a time.
  final VoicePlayback voice;

  /// Push notifications (Android phones of the server build), or null.
  final PushSetup? push;
  final SellerStore seller;

  /// Selected bottom tab (0 home, 1 catalog, 2 cart, 3 chats, 4 profile).
  final ValueNotifier<int> tab;
  final ValueNotifier<CatalogRequest?> catalogRequest;

  static AppScope of(BuildContext context) => context.getInheritedWidgetOfExactType<AppScope>()!;

  @override
  bool updateShouldNotify(AppScope oldWidget) => false;
}

extension AppContext on BuildContext {
  AppLocalizations get l10n => AppLocalizations.of(this);
  AppPalette get palette => AppPalette.of(this);
  TextTheme get text => Theme.of(this).textTheme;
  AppScope get app => AppScope.of(this);
  Locale get locale => Localizations.localeOf(this);

  /// Opens a bottom tab from anywhere, closing pushed screens first.
  void goToTab(int index) {
    Navigator.of(this).popUntil((route) => route.isFirst);
    app.tab.value = index;
  }

  void openCatalog({String? categoryId, bool shops = false, bool focusSearch = false}) {
    app.catalogRequest.value = CatalogRequest(categoryId: categoryId, shops: shops, focusSearch: focusSearch);
    goToTab(1);
  }

  void showMessage(String message, {String? actionLabel, VoidCallback? onAction}) {
    ScaffoldMessenger.of(this)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          action: actionLabel == null ? null : SnackBarAction(label: actionLabel, onPressed: onAction ?? () {}),
        ),
      );
  }

  /// True when the seller panel works with the server, false in the demo build or for non-sellers.
  bool get realSeller => app.auth.serverConnected && app.auth.user?.role == UserRole.seller;

  /// Placeholder for actions that arrive on later days (login, uploads, voice).
  void comingSoon() => showMessage(l10n.comingSoon);
}
