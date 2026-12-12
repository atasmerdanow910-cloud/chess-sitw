import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_ru.dart';
import 'app_localizations_tk.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale) : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate = _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates = <LocalizationsDelegate<dynamic>>[
    delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
  ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[Locale('ru'), Locale('tk')];

  /// No description provided for @appName.
  ///
  /// In ru, this message translates to:
  /// **'Bazar TM'**
  String get appName;

  /// No description provided for @tabHome.
  ///
  /// In ru, this message translates to:
  /// **'Главная'**
  String get tabHome;

  /// No description provided for @tabCatalog.
  ///
  /// In ru, this message translates to:
  /// **'Каталог'**
  String get tabCatalog;

  /// No description provided for @tabCart.
  ///
  /// In ru, this message translates to:
  /// **'Корзина'**
  String get tabCart;

  /// No description provided for @tabChats.
  ///
  /// In ru, this message translates to:
  /// **'Чаты'**
  String get tabChats;

  /// No description provided for @tabProfile.
  ///
  /// In ru, this message translates to:
  /// **'Профиль'**
  String get tabProfile;

  /// No description provided for @chooseLanguage.
  ///
  /// In ru, this message translates to:
  /// **'Выберите язык'**
  String get chooseLanguage;

  /// No description provided for @chooseLanguageHint.
  ///
  /// In ru, this message translates to:
  /// **'Язык можно поменять в профиле'**
  String get chooseLanguageHint;

  /// No description provided for @continueButton.
  ///
  /// In ru, this message translates to:
  /// **'Продолжить'**
  String get continueButton;

  /// No description provided for @searchHint.
  ///
  /// In ru, this message translates to:
  /// **'Поиск товаров и магазинов'**
  String get searchHint;

  /// No description provided for @bannerTitle1.
  ///
  /// In ru, this message translates to:
  /// **'Новые поступления из Китая'**
  String get bannerTitle1;

  /// No description provided for @bannerText1.
  ///
  /// In ru, this message translates to:
  /// **'Каждую неделю — новые товары от торговцев'**
  String get bannerText1;

  /// No description provided for @bannerTitle2.
  ///
  /// In ru, this message translates to:
  /// **'Проверенные торговцы'**
  String get bannerTitle2;

  /// No description provided for @bannerText2.
  ///
  /// In ru, this message translates to:
  /// **'Владелец площадки лично знакомится с каждым'**
  String get bannerText2;

  /// No description provided for @bannerTitle3.
  ///
  /// In ru, this message translates to:
  /// **'Оплата при получении'**
  String get bannerTitle3;

  /// No description provided for @bannerText3.
  ///
  /// In ru, this message translates to:
  /// **'Детали заказа обсудите с торговцем в чате'**
  String get bannerText3;

  /// No description provided for @categories.
  ///
  /// In ru, this message translates to:
  /// **'Категории'**
  String get categories;

  /// No description provided for @popularShops.
  ///
  /// In ru, this message translates to:
  /// **'Популярные магазины'**
  String get popularShops;

  /// No description provided for @newProducts.
  ///
  /// In ru, this message translates to:
  /// **'Новые товары'**
  String get newProducts;

  /// No description provided for @seeAll.
  ///
  /// In ru, this message translates to:
  /// **'Все'**
  String get seeAll;

  /// No description provided for @greeting.
  ///
  /// In ru, this message translates to:
  /// **'Добро пожаловать'**
  String get greeting;

  /// No description provided for @productsTab.
  ///
  /// In ru, this message translates to:
  /// **'Товары'**
  String get productsTab;

  /// No description provided for @shopsTab.
  ///
  /// In ru, this message translates to:
  /// **'Магазины'**
  String get shopsTab;

  /// No description provided for @filters.
  ///
  /// In ru, this message translates to:
  /// **'Фильтры'**
  String get filters;

  /// No description provided for @price.
  ///
  /// In ru, this message translates to:
  /// **'Цена, TMT'**
  String get price;

  /// No description provided for @priceFrom.
  ///
  /// In ru, this message translates to:
  /// **'от'**
  String get priceFrom;

  /// No description provided for @priceTo.
  ///
  /// In ru, this message translates to:
  /// **'до'**
  String get priceTo;

  /// No description provided for @allCategories.
  ///
  /// In ru, this message translates to:
  /// **'Все категории'**
  String get allCategories;

  /// No description provided for @apply.
  ///
  /// In ru, this message translates to:
  /// **'Применить'**
  String get apply;

  /// No description provided for @reset.
  ///
  /// In ru, this message translates to:
  /// **'Сбросить'**
  String get reset;

  /// No description provided for @nothingFound.
  ///
  /// In ru, this message translates to:
  /// **'Ничего не найдено'**
  String get nothingFound;

  /// No description provided for @nothingFoundHint.
  ///
  /// In ru, this message translates to:
  /// **'Измените запрос или фильтры'**
  String get nothingFoundHint;

  /// No description provided for @foundCount.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, one{Найден {count} товар} few{Найдено {count} товара} many{Найдено {count} товаров} other{Найдено {count} товара}}'**
  String foundCount(int count);

  /// No description provided for @inStock.
  ///
  /// In ru, this message translates to:
  /// **'В наличии: {count} шт.'**
  String inStock(int count);

  /// No description provided for @outOfStock.
  ///
  /// In ru, this message translates to:
  /// **'Нет в наличии'**
  String get outOfStock;

  /// No description provided for @addToCart.
  ///
  /// In ru, this message translates to:
  /// **'В корзину'**
  String get addToCart;

  /// No description provided for @inCart.
  ///
  /// In ru, this message translates to:
  /// **'В корзине'**
  String get inCart;

  /// No description provided for @addedToCart.
  ///
  /// In ru, this message translates to:
  /// **'Добавлено в корзину'**
  String get addedToCart;

  /// No description provided for @chatWithSeller.
  ///
  /// In ru, this message translates to:
  /// **'Написать'**
  String get chatWithSeller;

  /// No description provided for @description.
  ///
  /// In ru, this message translates to:
  /// **'Описание'**
  String get description;

  /// No description provided for @color.
  ///
  /// In ru, this message translates to:
  /// **'Цвет'**
  String get color;

  /// No description provided for @size.
  ///
  /// In ru, this message translates to:
  /// **'Размер'**
  String get size;

  /// No description provided for @openShop.
  ///
  /// In ru, this message translates to:
  /// **'В магазин'**
  String get openShop;

  /// No description provided for @addToFavorites.
  ///
  /// In ru, this message translates to:
  /// **'В избранное'**
  String get addToFavorites;

  /// No description provided for @removeFromFavorites.
  ///
  /// In ru, this message translates to:
  /// **'Убрать из избранного'**
  String get removeFromFavorites;

  /// No description provided for @report.
  ///
  /// In ru, this message translates to:
  /// **'Пожаловаться'**
  String get report;

  /// No description provided for @reportSent.
  ///
  /// In ru, this message translates to:
  /// **'Жалоба отправлена владельцу площадки'**
  String get reportSent;

  /// No description provided for @reviewsCount.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, one{{count} отзыв} few{{count} отзыва} many{{count} отзывов} other{{count} отзыва}}'**
  String reviewsCount(int count);

  /// No description provided for @productsCount.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, one{{count} товар} few{{count} товара} many{{count} товаров} other{{count} товара}}'**
  String productsCount(int count);

  /// No description provided for @workingHours.
  ///
  /// In ru, this message translates to:
  /// **'Часы работы'**
  String get workingHours;

  /// No description provided for @address.
  ///
  /// In ru, this message translates to:
  /// **'Адрес'**
  String get address;

  /// No description provided for @verifiedSeller.
  ///
  /// In ru, this message translates to:
  /// **'Проверенный торговец'**
  String get verifiedSeller;

  /// No description provided for @aboutShop.
  ///
  /// In ru, this message translates to:
  /// **'О магазине'**
  String get aboutShop;

  /// No description provided for @cartTitle.
  ///
  /// In ru, this message translates to:
  /// **'Корзина'**
  String get cartTitle;

  /// No description provided for @cartEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Корзина пуста'**
  String get cartEmpty;

  /// No description provided for @cartEmptyHint.
  ///
  /// In ru, this message translates to:
  /// **'Добавьте товары из каталога — заказ оформляется в каждом магазине отдельно'**
  String get cartEmptyHint;

  /// No description provided for @goToCatalog.
  ///
  /// In ru, this message translates to:
  /// **'Перейти в каталог'**
  String get goToCatalog;

  /// No description provided for @oneShopNote.
  ///
  /// In ru, this message translates to:
  /// **'Заказ оформляется отдельно для каждого магазина'**
  String get oneShopNote;

  /// No description provided for @total.
  ///
  /// In ru, this message translates to:
  /// **'Итого'**
  String get total;

  /// No description provided for @checkout.
  ///
  /// In ru, this message translates to:
  /// **'Оформить заказ'**
  String get checkout;

  /// No description provided for @checkoutTitle.
  ///
  /// In ru, this message translates to:
  /// **'Оформление заказа'**
  String get checkoutTitle;

  /// No description provided for @yourName.
  ///
  /// In ru, this message translates to:
  /// **'Ваше имя'**
  String get yourName;

  /// No description provided for @phone.
  ///
  /// In ru, this message translates to:
  /// **'Телефон'**
  String get phone;

  /// No description provided for @deliveryAddress.
  ///
  /// In ru, this message translates to:
  /// **'Адрес доставки'**
  String get deliveryAddress;

  /// No description provided for @comment.
  ///
  /// In ru, this message translates to:
  /// **'Комментарий для торговца'**
  String get comment;

  /// No description provided for @paymentNote.
  ///
  /// In ru, this message translates to:
  /// **'Онлайн-оплаты нет: оплата при получении или переводом. Детали обсудите с торговцем в чате.'**
  String get paymentNote;

  /// No description provided for @placeOrder.
  ///
  /// In ru, this message translates to:
  /// **'Подтвердить заказ'**
  String get placeOrder;

  /// No description provided for @orderPlaced.
  ///
  /// In ru, this message translates to:
  /// **'Заказ отправлен торговцу'**
  String get orderPlaced;

  /// No description provided for @orderNumber.
  ///
  /// In ru, this message translates to:
  /// **'Заказ № {id}'**
  String orderNumber(String id);

  /// No description provided for @requiredField.
  ///
  /// In ru, this message translates to:
  /// **'Заполните это поле'**
  String get requiredField;

  /// No description provided for @invalidPhone.
  ///
  /// In ru, this message translates to:
  /// **'Номер в формате +993 6X XXXXXX'**
  String get invalidPhone;

  /// No description provided for @ordersTitle.
  ///
  /// In ru, this message translates to:
  /// **'Мои заказы'**
  String get ordersTitle;

  /// No description provided for @ordersEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Заказов пока нет'**
  String get ordersEmpty;

  /// No description provided for @statusNew.
  ///
  /// In ru, this message translates to:
  /// **'Новый'**
  String get statusNew;

  /// No description provided for @statusConfirmed.
  ///
  /// In ru, this message translates to:
  /// **'Подтверждён'**
  String get statusConfirmed;

  /// No description provided for @statusShipping.
  ///
  /// In ru, this message translates to:
  /// **'В пути'**
  String get statusShipping;

  /// No description provided for @statusDelivered.
  ///
  /// In ru, this message translates to:
  /// **'Выдан'**
  String get statusDelivered;

  /// No description provided for @statusCancelled.
  ///
  /// In ru, this message translates to:
  /// **'Отменён'**
  String get statusCancelled;

  /// No description provided for @chatsTitle.
  ///
  /// In ru, this message translates to:
  /// **'Чаты'**
  String get chatsTitle;

  /// No description provided for @chatsEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Сообщений пока нет'**
  String get chatsEmpty;

  /// No description provided for @chatsEmptyHint.
  ///
  /// In ru, this message translates to:
  /// **'Откройте товар и нажмите «Написать»'**
  String get chatsEmptyHint;

  /// No description provided for @messageHint.
  ///
  /// In ru, this message translates to:
  /// **'Сообщение…'**
  String get messageHint;

  /// No description provided for @typing.
  ///
  /// In ru, this message translates to:
  /// **'печатает…'**
  String get typing;

  /// No description provided for @online.
  ///
  /// In ru, this message translates to:
  /// **'в сети'**
  String get online;

  /// No description provided for @photo.
  ///
  /// In ru, this message translates to:
  /// **'Фото'**
  String get photo;

  /// No description provided for @voiceMessage.
  ///
  /// In ru, this message translates to:
  /// **'Голосовое'**
  String get voiceMessage;

  /// No description provided for @chatProtected.
  ///
  /// In ru, this message translates to:
  /// **'Переписку видите только вы и торговец'**
  String get chatProtected;

  /// No description provided for @attach.
  ///
  /// In ru, this message translates to:
  /// **'Прикрепить'**
  String get attach;

  /// No description provided for @send.
  ///
  /// In ru, this message translates to:
  /// **'Отправить'**
  String get send;

  /// No description provided for @recordVoice.
  ///
  /// In ru, this message translates to:
  /// **'Записать голосовое'**
  String get recordVoice;

  /// No description provided for @profileTitle.
  ///
  /// In ru, this message translates to:
  /// **'Профиль'**
  String get profileTitle;

  /// No description provided for @guest.
  ///
  /// In ru, this message translates to:
  /// **'Гость'**
  String get guest;

  /// No description provided for @guestHint.
  ///
  /// In ru, this message translates to:
  /// **'Войдите, чтобы оформлять заказы и писать торговцам'**
  String get guestHint;

  /// No description provided for @signIn.
  ///
  /// In ru, this message translates to:
  /// **'Войти'**
  String get signIn;

  /// No description provided for @signInGoogle.
  ///
  /// In ru, this message translates to:
  /// **'Войти через Google'**
  String get signInGoogle;

  /// No description provided for @signInPhone.
  ///
  /// In ru, this message translates to:
  /// **'Войти по номеру телефона'**
  String get signInPhone;

  /// No description provided for @googleFallbackHint.
  ///
  /// In ru, this message translates to:
  /// **'Если Google не открывается, войдите по номеру телефона и паролю'**
  String get googleFallbackHint;

  /// No description provided for @password.
  ///
  /// In ru, this message translates to:
  /// **'Пароль'**
  String get password;

  /// No description provided for @register.
  ///
  /// In ru, this message translates to:
  /// **'Регистрация'**
  String get register;

  /// No description provided for @noAccount.
  ///
  /// In ru, this message translates to:
  /// **'Нет аккаунта? Зарегистрируйтесь'**
  String get noAccount;

  /// No description provided for @haveAccount.
  ///
  /// In ru, this message translates to:
  /// **'Уже есть аккаунт? Войдите'**
  String get haveAccount;

  /// No description provided for @comingSoon.
  ///
  /// In ru, this message translates to:
  /// **'Скоро будет доступно'**
  String get comingSoon;

  /// No description provided for @favorites.
  ///
  /// In ru, this message translates to:
  /// **'Избранное'**
  String get favorites;

  /// No description provided for @favoritesEmpty.
  ///
  /// In ru, this message translates to:
  /// **'В избранном пусто'**
  String get favoritesEmpty;

  /// No description provided for @language.
  ///
  /// In ru, this message translates to:
  /// **'Язык'**
  String get language;

  /// No description provided for @theme.
  ///
  /// In ru, this message translates to:
  /// **'Тема'**
  String get theme;

  /// No description provided for @themeSystem.
  ///
  /// In ru, this message translates to:
  /// **'Авто'**
  String get themeSystem;

  /// No description provided for @themeLight.
  ///
  /// In ru, this message translates to:
  /// **'Светлая'**
  String get themeLight;

  /// No description provided for @themeDark.
  ///
  /// In ru, this message translates to:
  /// **'Тёмная'**
  String get themeDark;

  /// No description provided for @iAmSeller.
  ///
  /// In ru, this message translates to:
  /// **'Я торговец'**
  String get iAmSeller;

  /// No description provided for @sellerInviteHint.
  ///
  /// In ru, this message translates to:
  /// **'Магазины открывает владелец площадки после личной встречи. Введите код приглашения, который он вам дал.'**
  String get sellerInviteHint;

  /// No description provided for @inviteCode.
  ///
  /// In ru, this message translates to:
  /// **'Код приглашения'**
  String get inviteCode;

  /// No description provided for @sellerPanel.
  ///
  /// In ru, this message translates to:
  /// **'Панель торговца'**
  String get sellerPanel;

  /// No description provided for @demoSellerMode.
  ///
  /// In ru, this message translates to:
  /// **'Показать панель торговца (демо)'**
  String get demoSellerMode;

  /// No description provided for @privacy.
  ///
  /// In ru, this message translates to:
  /// **'Конфиденциальность и правила'**
  String get privacy;

  /// No description provided for @support.
  ///
  /// In ru, this message translates to:
  /// **'Поддержка'**
  String get support;

  /// No description provided for @version.
  ///
  /// In ru, this message translates to:
  /// **'Версия {version}'**
  String version(String version);

  /// No description provided for @sellerOverview.
  ///
  /// In ru, this message translates to:
  /// **'Обзор'**
  String get sellerOverview;

  /// No description provided for @subscription.
  ///
  /// In ru, this message translates to:
  /// **'Подписка'**
  String get subscription;

  /// No description provided for @paidUntil.
  ///
  /// In ru, this message translates to:
  /// **'Оплачено до {date}'**
  String paidUntil(String date);

  /// No description provided for @daysLeft.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, one{Остался {count} день} few{Осталось {count} дня} many{Осталось {count} дней} other{Осталось {count} дня}}'**
  String daysLeft(int count);

  /// No description provided for @subscriptionSoon.
  ///
  /// In ru, this message translates to:
  /// **'Подписка скоро закончится — свяжитесь с владельцем площадки'**
  String get subscriptionSoon;

  /// No description provided for @planName.
  ///
  /// In ru, this message translates to:
  /// **'Тариф «{name}»'**
  String planName(String name);

  /// No description provided for @statViews.
  ///
  /// In ru, this message translates to:
  /// **'Просмотры'**
  String get statViews;

  /// No description provided for @statOrders.
  ///
  /// In ru, this message translates to:
  /// **'Заказы'**
  String get statOrders;

  /// No description provided for @statRevenue.
  ///
  /// In ru, this message translates to:
  /// **'Выручка, TMT'**
  String get statRevenue;

  /// No description provided for @statProducts.
  ///
  /// In ru, this message translates to:
  /// **'Товары'**
  String get statProducts;

  /// No description provided for @last30Days.
  ///
  /// In ru, this message translates to:
  /// **'за 30 дней'**
  String get last30Days;

  /// No description provided for @popularProducts.
  ///
  /// In ru, this message translates to:
  /// **'Популярные товары'**
  String get popularProducts;

  /// No description provided for @addProduct.
  ///
  /// In ru, this message translates to:
  /// **'Добавить товар'**
  String get addProduct;

  /// No description provided for @editProduct.
  ///
  /// In ru, this message translates to:
  /// **'Изменить товар'**
  String get editProduct;

  /// No description provided for @productTitle.
  ///
  /// In ru, this message translates to:
  /// **'Название'**
  String get productTitle;

  /// No description provided for @stock.
  ///
  /// In ru, this message translates to:
  /// **'Остаток, шт.'**
  String get stock;

  /// No description provided for @category.
  ///
  /// In ru, this message translates to:
  /// **'Категория'**
  String get category;

  /// No description provided for @variants.
  ///
  /// In ru, this message translates to:
  /// **'Варианты (цвет, размер)'**
  String get variants;

  /// No description provided for @variantsHint.
  ///
  /// In ru, this message translates to:
  /// **'Например: красный, синий'**
  String get variantsHint;

  /// No description provided for @photosVideo.
  ///
  /// In ru, this message translates to:
  /// **'Фото и видео'**
  String get photosVideo;

  /// No description provided for @addPhoto.
  ///
  /// In ru, this message translates to:
  /// **'Добавить'**
  String get addPhoto;

  /// No description provided for @save.
  ///
  /// In ru, this message translates to:
  /// **'Сохранить'**
  String get save;

  /// No description provided for @saved.
  ///
  /// In ru, this message translates to:
  /// **'Сохранено'**
  String get saved;

  /// No description provided for @hidden.
  ///
  /// In ru, this message translates to:
  /// **'Скрыт'**
  String get hidden;

  /// No description provided for @visible.
  ///
  /// In ru, this message translates to:
  /// **'В продаже'**
  String get visible;

  /// No description provided for @hide.
  ///
  /// In ru, this message translates to:
  /// **'Скрыть'**
  String get hide;

  /// No description provided for @show.
  ///
  /// In ru, this message translates to:
  /// **'Показать'**
  String get show;

  /// No description provided for @delete.
  ///
  /// In ru, this message translates to:
  /// **'Удалить'**
  String get delete;

  /// No description provided for @deleteProductQuestion.
  ///
  /// In ru, this message translates to:
  /// **'Удалить товар?'**
  String get deleteProductQuestion;

  /// No description provided for @deleteProductText.
  ///
  /// In ru, this message translates to:
  /// **'Товар пропадёт из магазина. Это действие нельзя отменить.'**
  String get deleteProductText;

  /// No description provided for @cancel.
  ///
  /// In ru, this message translates to:
  /// **'Отмена'**
  String get cancel;

  /// No description provided for @sellerOrders.
  ///
  /// In ru, this message translates to:
  /// **'Заказы'**
  String get sellerOrders;

  /// No description provided for @sellerProducts.
  ///
  /// In ru, this message translates to:
  /// **'Товары'**
  String get sellerProducts;

  /// No description provided for @shopProfile.
  ///
  /// In ru, this message translates to:
  /// **'Магазин'**
  String get shopProfile;

  /// No description provided for @changeStatus.
  ///
  /// In ru, this message translates to:
  /// **'Изменить статус'**
  String get changeStatus;

  /// No description provided for @customer.
  ///
  /// In ru, this message translates to:
  /// **'Покупатель'**
  String get customer;

  /// No description provided for @shopName.
  ///
  /// In ru, this message translates to:
  /// **'Название магазина'**
  String get shopName;

  /// No description provided for @shopDescription.
  ///
  /// In ru, this message translates to:
  /// **'Описание магазина'**
  String get shopDescription;

  /// No description provided for @marketAddress.
  ///
  /// In ru, this message translates to:
  /// **'Рынок или адрес'**
  String get marketAddress;

  /// No description provided for @legalName.
  ///
  /// In ru, this message translates to:
  /// **'Юрлицо или ИП (необязательно)'**
  String get legalName;

  /// No description provided for @returnPolicy.
  ///
  /// In ru, this message translates to:
  /// **'Правила возврата'**
  String get returnPolicy;

  /// No description provided for @logo.
  ///
  /// In ru, this message translates to:
  /// **'Логотип'**
  String get logo;

  /// No description provided for @or.
  ///
  /// In ru, this message translates to:
  /// **'или'**
  String get or;

  /// No description provided for @forgotPassword.
  ///
  /// In ru, this message translates to:
  /// **'Забыли пароль?'**
  String get forgotPassword;

  /// No description provided for @favoritesEmptyHint.
  ///
  /// In ru, this message translates to:
  /// **'Нажмите ♡ на товаре, чтобы сохранить его здесь'**
  String get favoritesEmptyHint;

  /// No description provided for @video.
  ///
  /// In ru, this message translates to:
  /// **'Видео'**
  String get video;

  /// No description provided for @openChat.
  ///
  /// In ru, this message translates to:
  /// **'Открыть чат'**
  String get openChat;

  /// No description provided for @orderPlacedHint.
  ///
  /// In ru, this message translates to:
  /// **'Торговец подтвердит заказ и напишет вам в чате'**
  String get orderPlacedHint;

  /// No description provided for @moreFromShop.
  ///
  /// In ru, this message translates to:
  /// **'Ещё в этом магазине'**
  String get moreFromShop;

  /// No description provided for @productsEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Товаров пока нет'**
  String get productsEmpty;

  /// No description provided for @sort.
  ///
  /// In ru, this message translates to:
  /// **'Сортировка'**
  String get sort;

  /// No description provided for @sortPopular.
  ///
  /// In ru, this message translates to:
  /// **'Популярные'**
  String get sortPopular;

  /// No description provided for @sortCheap.
  ///
  /// In ru, this message translates to:
  /// **'Сначала дешёвые'**
  String get sortCheap;

  /// No description provided for @sortExpensive.
  ///
  /// In ru, this message translates to:
  /// **'Сначала дорогие'**
  String get sortExpensive;

  /// No description provided for @sortNew.
  ///
  /// In ru, this message translates to:
  /// **'Сначала новые'**
  String get sortNew;

  /// No description provided for @reportTitle.
  ///
  /// In ru, this message translates to:
  /// **'Что не так?'**
  String get reportTitle;

  /// No description provided for @reasonFraud.
  ///
  /// In ru, this message translates to:
  /// **'Мошенничество'**
  String get reasonFraud;

  /// No description provided for @reasonProhibited.
  ///
  /// In ru, this message translates to:
  /// **'Запрещённый товар'**
  String get reasonProhibited;

  /// No description provided for @reasonWrongInfo.
  ///
  /// In ru, this message translates to:
  /// **'Неверное описание или цена'**
  String get reasonWrongInfo;

  /// No description provided for @reasonOther.
  ///
  /// In ru, this message translates to:
  /// **'Другое'**
  String get reasonOther;

  /// No description provided for @planTrial.
  ///
  /// In ru, this message translates to:
  /// **'Пробный'**
  String get planTrial;

  /// No description provided for @planStart.
  ///
  /// In ru, this message translates to:
  /// **'Старт'**
  String get planStart;

  /// No description provided for @planBusiness.
  ///
  /// In ru, this message translates to:
  /// **'Бизнес'**
  String get planBusiness;

  /// No description provided for @planPro.
  ///
  /// In ru, this message translates to:
  /// **'Про'**
  String get planPro;

  /// No description provided for @subscriptionActive.
  ///
  /// In ru, this message translates to:
  /// **'Подписка активна'**
  String get subscriptionActive;

  /// No description provided for @contactOwner.
  ///
  /// In ru, this message translates to:
  /// **'Написать владельцу площадки'**
  String get contactOwner;

  /// No description provided for @demoData.
  ///
  /// In ru, this message translates to:
  /// **'Демо-режим: тестовые данные'**
  String get demoData;

  /// No description provided for @markConfirmed.
  ///
  /// In ru, this message translates to:
  /// **'Подтвердить заказ'**
  String get markConfirmed;

  /// No description provided for @markShipping.
  ///
  /// In ru, this message translates to:
  /// **'Отправить покупателю'**
  String get markShipping;

  /// No description provided for @markDelivered.
  ///
  /// In ru, this message translates to:
  /// **'Отметить: выдан'**
  String get markDelivered;

  /// No description provided for @markCancelled.
  ///
  /// In ru, this message translates to:
  /// **'Отменить заказ'**
  String get markCancelled;

  /// No description provided for @lowStock.
  ///
  /// In ru, this message translates to:
  /// **'Осталось мало'**
  String get lowStock;

  /// No description provided for @viewsCount.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, one{{count} просмотр} few{{count} просмотра} many{{count} просмотров} other{{count} просмотра}}'**
  String viewsCount(int count);

  /// No description provided for @photoCompressNote.
  ///
  /// In ru, this message translates to:
  /// **'Фото сжимаются до 1280 px — так покупатели тратят меньше интернета'**
  String get photoCompressNote;

  /// No description provided for @invalidNumber.
  ///
  /// In ru, this message translates to:
  /// **'Введите число'**
  String get invalidNumber;

  /// No description provided for @hiddenHint.
  ///
  /// In ru, this message translates to:
  /// **'Скрытый товар покупатели не видят'**
  String get hiddenHint;

  /// No description provided for @today.
  ///
  /// In ru, this message translates to:
  /// **'Сегодня'**
  String get today;

  /// No description provided for @yesterday.
  ///
  /// In ru, this message translates to:
  /// **'Вчера'**
  String get yesterday;

  /// No description provided for @addressHint.
  ///
  /// In ru, this message translates to:
  /// **'Город, улица, дом — или «заберу на рынке»'**
  String get addressHint;

  /// No description provided for @optional.
  ///
  /// In ru, this message translates to:
  /// **'необязательно'**
  String get optional;

  /// No description provided for @newBadge.
  ///
  /// In ru, this message translates to:
  /// **'Новинка'**
  String get newBadge;

  /// No description provided for @statistics.
  ///
  /// In ru, this message translates to:
  /// **'Статистика'**
  String get statistics;

  /// No description provided for @signOut.
  ///
  /// In ru, this message translates to:
  /// **'Выйти'**
  String get signOut;

  /// No description provided for @signOutAll.
  ///
  /// In ru, this message translates to:
  /// **'Выйти на всех устройствах'**
  String get signOutAll;

  /// No description provided for @signOutAllQuestion.
  ///
  /// In ru, this message translates to:
  /// **'Выйти на всех устройствах?'**
  String get signOutAllQuestion;

  /// No description provided for @signOutAllText.
  ///
  /// In ru, this message translates to:
  /// **'Понадобится заново войти на каждом телефоне.'**
  String get signOutAllText;

  /// No description provided for @changePassword.
  ///
  /// In ru, this message translates to:
  /// **'Сменить пароль'**
  String get changePassword;

  /// No description provided for @currentPassword.
  ///
  /// In ru, this message translates to:
  /// **'Текущий пароль'**
  String get currentPassword;

  /// No description provided for @newPassword.
  ///
  /// In ru, this message translates to:
  /// **'Новый пароль'**
  String get newPassword;

  /// No description provided for @repeatPassword.
  ///
  /// In ru, this message translates to:
  /// **'Повторите пароль'**
  String get repeatPassword;

  /// No description provided for @passwordsDontMatch.
  ///
  /// In ru, this message translates to:
  /// **'Пароли не совпадают'**
  String get passwordsDontMatch;

  /// No description provided for @passwordRules.
  ///
  /// In ru, this message translates to:
  /// **'Не короче 8 символов. Не 12345678 и не номер телефона.'**
  String get passwordRules;

  /// No description provided for @passwordChanged.
  ///
  /// In ru, this message translates to:
  /// **'Пароль изменён. На других телефонах нужно войти заново.'**
  String get passwordChanged;

  /// No description provided for @mustChangePassword.
  ///
  /// In ru, this message translates to:
  /// **'Вы вошли с временным паролем. Придумайте свой.'**
  String get mustChangePassword;

  /// No description provided for @forgotPasswordText.
  ///
  /// In ru, this message translates to:
  /// **'Напишите или позвоните владельцу площадки: он выдаст временный пароль, а потом вы придумаете новый.'**
  String get forgotPasswordText;

  /// No description provided for @roleBuyer.
  ///
  /// In ru, this message translates to:
  /// **'Покупатель'**
  String get roleBuyer;

  /// No description provided for @roleSeller.
  ///
  /// In ru, this message translates to:
  /// **'Торговец'**
  String get roleSeller;

  /// No description provided for @roleOwner.
  ///
  /// In ru, this message translates to:
  /// **'Владелец площадки'**
  String get roleOwner;

  /// No description provided for @ownerPanel.
  ///
  /// In ru, this message translates to:
  /// **'Панель владельца'**
  String get ownerPanel;

  /// No description provided for @signedIn.
  ///
  /// In ru, this message translates to:
  /// **'Вы вошли в аккаунт'**
  String get signedIn;

  /// No description provided for @accountCreated.
  ///
  /// In ru, this message translates to:
  /// **'Аккаунт создан'**
  String get accountCreated;

  /// No description provided for @sellerActivated.
  ///
  /// In ru, this message translates to:
  /// **'Готово! Ваш магазин открыт, первый месяц бесплатно.'**
  String get sellerActivated;

  /// No description provided for @serverNotConnected.
  ///
  /// In ru, this message translates to:
  /// **'Это демо-сборка: сервер ещё не подключён. Вход заработает, когда сервер будет запущен.'**
  String get serverNotConnected;

  /// No description provided for @signInFirst.
  ///
  /// In ru, this message translates to:
  /// **'Сначала войдите в аккаунт'**
  String get signInFirst;

  /// No description provided for @errInvalidCredentials.
  ///
  /// In ru, this message translates to:
  /// **'Неверный номер или пароль'**
  String get errInvalidCredentials;

  /// No description provided for @errPhoneTaken.
  ///
  /// In ru, this message translates to:
  /// **'Этот номер уже зарегистрирован. Войдите с ним.'**
  String get errPhoneTaken;

  /// No description provided for @errWeakPassword.
  ///
  /// In ru, this message translates to:
  /// **'Слишком простой пароль'**
  String get errWeakPassword;

  /// No description provided for @errTooManyAttempts.
  ///
  /// In ru, this message translates to:
  /// **'Слишком много неверных паролей. Попробуйте через 15 минут.'**
  String get errTooManyAttempts;

  /// No description provided for @errTooManyRequests.
  ///
  /// In ru, this message translates to:
  /// **'Слишком много попыток. Подождите немного.'**
  String get errTooManyRequests;

  /// No description provided for @errAccountBlocked.
  ///
  /// In ru, this message translates to:
  /// **'Аккаунт заблокирован. Свяжитесь с владельцем площадки.'**
  String get errAccountBlocked;

  /// No description provided for @errGoogleUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'Google сейчас недоступен. Войдите по номеру телефона и паролю.'**
  String get errGoogleUnavailable;

  /// No description provided for @errInviteInvalid.
  ///
  /// In ru, this message translates to:
  /// **'Код неверный, уже использован или устарел'**
  String get errInviteInvalid;

  /// No description provided for @errAlreadySeller.
  ///
  /// In ru, this message translates to:
  /// **'У этого аккаунта уже есть магазин'**
  String get errAlreadySeller;

  /// No description provided for @errWrongPassword.
  ///
  /// In ru, this message translates to:
  /// **'Текущий пароль неверный'**
  String get errWrongPassword;

  /// No description provided for @errNetwork.
  ///
  /// In ru, this message translates to:
  /// **'Нет связи с сервером. Проверьте интернет и попробуйте ещё раз.'**
  String get errNetwork;

  /// No description provided for @errSessionExpired.
  ///
  /// In ru, this message translates to:
  /// **'Сессия закончилась, войдите снова'**
  String get errSessionExpired;

  /// No description provided for @errUnknown.
  ///
  /// In ru, this message translates to:
  /// **'Что-то пошло не так. Попробуйте ещё раз.'**
  String get errUnknown;

  /// No description provided for @inviteSeller.
  ///
  /// In ru, this message translates to:
  /// **'Пригласить торговца'**
  String get inviteSeller;

  /// No description provided for @createInvite.
  ///
  /// In ru, this message translates to:
  /// **'Создать код'**
  String get createInvite;

  /// No description provided for @inviteCodeHint.
  ///
  /// In ru, this message translates to:
  /// **'Передайте код торговцу лично. Код работает один раз и 7 дней.'**
  String get inviteCodeHint;

  /// No description provided for @copy.
  ///
  /// In ru, this message translates to:
  /// **'Скопировать'**
  String get copy;

  /// No description provided for @copied.
  ///
  /// In ru, this message translates to:
  /// **'Скопировано'**
  String get copied;

  /// No description provided for @invitesTitle.
  ///
  /// In ru, this message translates to:
  /// **'Приглашения'**
  String get invitesTitle;

  /// No description provided for @invitesEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Приглашений пока нет'**
  String get invitesEmpty;

  /// No description provided for @inviteActive.
  ///
  /// In ru, this message translates to:
  /// **'Действует'**
  String get inviteActive;

  /// No description provided for @inviteUsed.
  ///
  /// In ru, this message translates to:
  /// **'Использован'**
  String get inviteUsed;

  /// No description provided for @inviteExpired.
  ///
  /// In ru, this message translates to:
  /// **'Истёк'**
  String get inviteExpired;

  /// No description provided for @inviteRevoked.
  ///
  /// In ru, this message translates to:
  /// **'Отменён'**
  String get inviteRevoked;

  /// No description provided for @revokeInvite.
  ///
  /// In ru, this message translates to:
  /// **'Отменить код'**
  String get revokeInvite;

  /// No description provided for @validUntil.
  ///
  /// In ru, this message translates to:
  /// **'до {date}'**
  String validUntil(String date);

  /// No description provided for @sellerName.
  ///
  /// In ru, this message translates to:
  /// **'Имя торговца'**
  String get sellerName;

  /// No description provided for @sellerPhoneOptional.
  ///
  /// In ru, this message translates to:
  /// **'Телефон торговца (необязательно)'**
  String get sellerPhoneOptional;

  /// No description provided for @productPhotos.
  ///
  /// In ru, this message translates to:
  /// **'Фото товара'**
  String get productPhotos;

  /// No description provided for @photoMain.
  ///
  /// In ru, this message translates to:
  /// **'Главное'**
  String get photoMain;

  /// No description provided for @makeMain.
  ///
  /// In ru, this message translates to:
  /// **'Сделать главным'**
  String get makeMain;

  /// No description provided for @removePhoto.
  ///
  /// In ru, this message translates to:
  /// **'Удалить фото'**
  String get removePhoto;

  /// No description provided for @photoFromGallery.
  ///
  /// In ru, this message translates to:
  /// **'Из галереи'**
  String get photoFromGallery;

  /// No description provided for @photoFromCamera.
  ///
  /// In ru, this message translates to:
  /// **'Снять камерой'**
  String get photoFromCamera;

  /// No description provided for @uploadingPhotos.
  ///
  /// In ru, this message translates to:
  /// **'Загружаю фото…'**
  String get uploadingPhotos;

  /// No description provided for @statInStock.
  ///
  /// In ru, this message translates to:
  /// **'В наличии'**
  String get statInStock;

  /// No description provided for @statHidden.
  ///
  /// In ru, this message translates to:
  /// **'Скрыто'**
  String get statHidden;

  /// No description provided for @statNoPhoto.
  ///
  /// In ru, this message translates to:
  /// **'Без фото'**
  String get statNoPhoto;

  /// No description provided for @needsAttention.
  ///
  /// In ru, this message translates to:
  /// **'Требуют внимания'**
  String get needsAttention;

  /// No description provided for @allGood.
  ///
  /// In ru, this message translates to:
  /// **'Все товары с фото и в наличии'**
  String get allGood;

  /// No description provided for @ordersLater.
  ///
  /// In ru, this message translates to:
  /// **'Заказы появятся здесь, когда покупатели начнут оформлять их через сервер (день 5).'**
  String get ordersLater;

  /// No description provided for @invalidPrice.
  ///
  /// In ru, this message translates to:
  /// **'Введите цену, например 1250 или 99,50'**
  String get invalidPrice;

  /// No description provided for @replace.
  ///
  /// In ru, this message translates to:
  /// **'Заменить'**
  String get replace;

  /// No description provided for @errFileTooLarge.
  ///
  /// In ru, this message translates to:
  /// **'Файл больше 8 МБ'**
  String get errFileTooLarge;

  /// No description provided for @errInvalidImage.
  ///
  /// In ru, this message translates to:
  /// **'Это не фото. Подойдут JPG, PNG или WebP.'**
  String get errInvalidImage;

  /// No description provided for @errTooManyPhotos.
  ///
  /// In ru, this message translates to:
  /// **'Не больше 10 фото на товар'**
  String get errTooManyPhotos;

  /// No description provided for @errDiskFull.
  ///
  /// In ru, this message translates to:
  /// **'На сервере закончилось место. Сообщите владельцу площадки.'**
  String get errDiskFull;

  /// No description provided for @errShopBlocked.
  ///
  /// In ru, this message translates to:
  /// **'Магазин не активен. Свяжитесь с владельцем площадки.'**
  String get errShopBlocked;

  /// No description provided for @errServerUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'Сервер временно недоступен. Попробуйте позже.'**
  String get errServerUnavailable;

  /// No description provided for @retry.
  ///
  /// In ru, this message translates to:
  /// **'Повторить'**
  String get retry;

  /// No description provided for @loadError.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось загрузить'**
  String get loadError;

  /// No description provided for @offline.
  ///
  /// In ru, this message translates to:
  /// **'Нет подключения к интернету'**
  String get offline;

  /// No description provided for @noReviewsYet.
  ///
  /// In ru, this message translates to:
  /// **'Пока без отзывов'**
  String get noReviewsYet;

  /// No description provided for @signInForFavorites.
  ///
  /// In ru, this message translates to:
  /// **'Войдите, чтобы сохранять избранное'**
  String get signInForFavorites;

  /// No description provided for @showPhone.
  ///
  /// In ru, this message translates to:
  /// **'Показать телефон'**
  String get showPhone;

  /// No description provided for @signInForPhone.
  ///
  /// In ru, this message translates to:
  /// **'Войдите, чтобы увидеть телефон магазина'**
  String get signInForPhone;

  /// No description provided for @shopPhone.
  ///
  /// In ru, this message translates to:
  /// **'Телефон магазина'**
  String get shopPhone;

  /// No description provided for @productUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'Товар снят с продажи'**
  String get productUnavailable;

  /// No description provided for @loadFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось загрузить'**
  String get loadFailed;

  /// No description provided for @priceMinLabel.
  ///
  /// In ru, this message translates to:
  /// **'Цена от, TMT'**
  String get priceMinLabel;

  /// No description provided for @priceMaxLabel.
  ///
  /// In ru, this message translates to:
  /// **'Цена до, TMT'**
  String get priceMaxLabel;

  /// No description provided for @shopLegalName.
  ///
  /// In ru, this message translates to:
  /// **'Юрлицо или ИП'**
  String get shopLegalName;

  /// No description provided for @signInToOrder.
  ///
  /// In ru, this message translates to:
  /// **'Войдите, чтобы оформить заказ'**
  String get signInToOrder;

  /// No description provided for @signInForOrders.
  ///
  /// In ru, this message translates to:
  /// **'Войдите, чтобы видеть свои заказы'**
  String get signInForOrders;

  /// No description provided for @errProductUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'Часть товаров уже не продаётся — они убраны из корзины'**
  String get errProductUnavailable;

  /// No description provided for @errOutOfStock.
  ///
  /// In ru, this message translates to:
  /// **'Столько нет в наличии: осталось {count} шт. Корзина исправлена'**
  String errOutOfStock(int count);

  /// No description provided for @errOwnShop.
  ///
  /// In ru, this message translates to:
  /// **'Нельзя заказать в своём магазине'**
  String get errOwnShop;

  /// No description provided for @errTooManyOpenOrders.
  ///
  /// In ru, this message translates to:
  /// **'Много заказов ждут ответа торговцев. Дождитесь ответа'**
  String get errTooManyOpenOrders;

  /// No description provided for @errInvalidStatusChange.
  ///
  /// In ru, this message translates to:
  /// **'Заказ уже изменился — данные обновлены'**
  String get errInvalidStatusChange;

  /// No description provided for @errInvalidVariant.
  ///
  /// In ru, this message translates to:
  /// **'Выберите цвет и размер заново'**
  String get errInvalidVariant;

  /// No description provided for @priceChangedNote.
  ///
  /// In ru, this message translates to:
  /// **'Торговец изменил цену: итог заказа {total}'**
  String priceChangedNote(String total);

  /// No description provided for @stockReservedNote.
  ///
  /// In ru, this message translates to:
  /// **'Товар отложен для вас, пока торговец не ответит'**
  String get stockReservedNote;

  /// No description provided for @cancelOrderQuestion.
  ///
  /// In ru, this message translates to:
  /// **'Отменить заказ?'**
  String get cancelOrderQuestion;

  /// No description provided for @cancelReasonLabel.
  ///
  /// In ru, this message translates to:
  /// **'Причина отмены'**
  String get cancelReasonLabel;

  /// No description provided for @cancelReasonOptional.
  ///
  /// In ru, this message translates to:
  /// **'Причина (необязательно)'**
  String get cancelReasonOptional;

  /// No description provided for @cancelReasonShopHint.
  ///
  /// In ru, this message translates to:
  /// **'Покупатель увидит причину'**
  String get cancelReasonShopHint;

  /// No description provided for @keepOrder.
  ///
  /// In ru, this message translates to:
  /// **'Не отменять'**
  String get keepOrder;

  /// No description provided for @orderHistory.
  ///
  /// In ru, this message translates to:
  /// **'История заказа'**
  String get orderHistory;

  /// No description provided for @cancelledByBuyer.
  ///
  /// In ru, this message translates to:
  /// **'Отменён покупателем'**
  String get cancelledByBuyer;

  /// No description provided for @cancelledByShop.
  ///
  /// In ru, this message translates to:
  /// **'Отменён магазином'**
  String get cancelledByShop;

  /// No description provided for @byBuyer.
  ///
  /// In ru, this message translates to:
  /// **'покупатель'**
  String get byBuyer;

  /// No description provided for @byShop.
  ///
  /// In ru, this message translates to:
  /// **'магазин'**
  String get byShop;

  /// No description provided for @newOrdersNotice.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, one{Новый заказ в вашем магазине} few{{count} новых заказа в вашем магазине} many{{count} новых заказов в вашем магазине} other{{count} новых заказа в вашем магазине}}'**
  String newOrdersNotice(int count);

  /// No description provided for @openAction.
  ///
  /// In ru, this message translates to:
  /// **'Открыть'**
  String get openAction;

  /// No description provided for @filterActive.
  ///
  /// In ru, this message translates to:
  /// **'В работе'**
  String get filterActive;

  /// No description provided for @filterAll.
  ///
  /// In ru, this message translates to:
  /// **'Все'**
  String get filterAll;

  /// No description provided for @waitingOrders.
  ///
  /// In ru, this message translates to:
  /// **'Ждут ответа: {count}'**
  String waitingOrders(int count);

  /// No description provided for @answerBuyersHint.
  ///
  /// In ru, this message translates to:
  /// **'Подтвердите заказ или напишите покупателю в чате'**
  String get answerBuyersHint;

  /// No description provided for @deliveryContact.
  ///
  /// In ru, this message translates to:
  /// **'Куда и кому'**
  String get deliveryContact;

  /// No description provided for @typingNow.
  ///
  /// In ru, this message translates to:
  /// **'печатает…'**
  String get typingNow;

  /// No description provided for @connecting.
  ///
  /// In ru, this message translates to:
  /// **'Подключение…'**
  String get connecting;

  /// No description provided for @waitingForNetwork.
  ///
  /// In ru, this message translates to:
  /// **'Нет связи — отправим, когда появится'**
  String get waitingForNetwork;

  /// No description provided for @messageFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не отправлено'**
  String get messageFailed;

  /// No description provided for @sending.
  ///
  /// In ru, this message translates to:
  /// **'Отправляется…'**
  String get sending;

  /// No description provided for @uploadingPercent.
  ///
  /// In ru, this message translates to:
  /// **'Загрузка {percent}%'**
  String uploadingPercent(int percent);

  /// No description provided for @fileDeleted.
  ///
  /// In ru, this message translates to:
  /// **'Файл удалён: файлы чатов хранятся год'**
  String get fileDeleted;

  /// No description provided for @aboutProduct.
  ///
  /// In ru, this message translates to:
  /// **'О товаре'**
  String get aboutProduct;

  /// No description provided for @aboutOrder.
  ///
  /// In ru, this message translates to:
  /// **'О заказе'**
  String get aboutOrder;

  /// No description provided for @notForSale.
  ///
  /// In ru, this message translates to:
  /// **'Нет в продаже'**
  String get notForSale;

  /// No description provided for @blockedByMe.
  ///
  /// In ru, this message translates to:
  /// **'Вы заблокировали этот диалог'**
  String get blockedByMe;

  /// No description provided for @blockedByPeer.
  ///
  /// In ru, this message translates to:
  /// **'Собеседник ограничил переписку'**
  String get blockedByPeer;

  /// No description provided for @shopBlockedChat.
  ///
  /// In ru, this message translates to:
  /// **'Магазин заблокирован площадкой: переписка недоступна'**
  String get shopBlockedChat;

  /// No description provided for @blockChat.
  ///
  /// In ru, this message translates to:
  /// **'Заблокировать'**
  String get blockChat;

  /// No description provided for @unblockChat.
  ///
  /// In ru, this message translates to:
  /// **'Разблокировать'**
  String get unblockChat;

  /// No description provided for @blockChatQuestion.
  ///
  /// In ru, this message translates to:
  /// **'Заблокировать диалог?'**
  String get blockChatQuestion;

  /// No description provided for @blockChatHint.
  ///
  /// In ru, this message translates to:
  /// **'Никто из вас не сможет писать, пока вы не разблокируете.'**
  String get blockChatHint;

  /// No description provided for @reasonSpam.
  ///
  /// In ru, this message translates to:
  /// **'Спам или реклама'**
  String get reasonSpam;

  /// No description provided for @reasonRude.
  ///
  /// In ru, this message translates to:
  /// **'Оскорбления'**
  String get reasonRude;

  /// No description provided for @takePhoto.
  ///
  /// In ru, this message translates to:
  /// **'Снять фото'**
  String get takePhoto;

  /// No description provided for @pickPhoto.
  ///
  /// In ru, this message translates to:
  /// **'Фото из галереи'**
  String get pickPhoto;

  /// No description provided for @recordVideo.
  ///
  /// In ru, this message translates to:
  /// **'Снять видео'**
  String get recordVideo;

  /// No description provided for @pickVideo.
  ///
  /// In ru, this message translates to:
  /// **'Видео из галереи'**
  String get pickVideo;

  /// No description provided for @compressingVideo.
  ///
  /// In ru, this message translates to:
  /// **'Сжимаем видео…'**
  String get compressingVideo;

  /// No description provided for @videoTooBig.
  ///
  /// In ru, this message translates to:
  /// **'Видео больше 30 МБ — снимите покороче'**
  String get videoTooBig;

  /// No description provided for @recordingVoice.
  ///
  /// In ru, this message translates to:
  /// **'Запись'**
  String get recordingVoice;

  /// No description provided for @micPermission.
  ///
  /// In ru, this message translates to:
  /// **'Разрешите приложению микрофон в настройках телефона'**
  String get micPermission;

  /// No description provided for @voiceOnPhoneOnly.
  ///
  /// In ru, this message translates to:
  /// **'Голосовые записываются в приложении на телефоне'**
  String get voiceOnPhoneOnly;

  /// No description provided for @writeToBuyer.
  ///
  /// In ru, this message translates to:
  /// **'Написать покупателю'**
  String get writeToBuyer;

  /// No description provided for @signInToChat.
  ///
  /// In ru, this message translates to:
  /// **'Войдите, чтобы написать торговцу'**
  String get signInToChat;

  /// No description provided for @errChatBlocked.
  ///
  /// In ru, this message translates to:
  /// **'Переписка в этом диалоге заблокирована'**
  String get errChatBlocked;

  /// No description provided for @errInvalidMedia.
  ///
  /// In ru, this message translates to:
  /// **'Этот файл не подходит: нужны фото, видео MP4 или голосовое'**
  String get errInvalidMedia;

  /// No description provided for @errFileMissing.
  ///
  /// In ru, this message translates to:
  /// **'Файла больше нет на телефоне'**
  String get errFileMissing;

  /// No description provided for @fileTooBig.
  ///
  /// In ru, this message translates to:
  /// **'Файл слишком большой'**
  String get fileTooBig;

  /// No description provided for @chatsAsShop.
  ///
  /// In ru, this message translates to:
  /// **'Покупатели'**
  String get chatsAsShop;

  /// No description provided for @chatsAsBuyer.
  ///
  /// In ru, this message translates to:
  /// **'Покупки'**
  String get chatsAsBuyer;

  /// No description provided for @pushOffHint.
  ///
  /// In ru, this message translates to:
  /// **'Включите уведомления, чтобы не пропускать сообщения и заказы'**
  String get pushOffHint;

  /// No description provided for @enableAction.
  ///
  /// In ru, this message translates to:
  /// **'Включить'**
  String get enableAction;

  /// No description provided for @chatFileSecurity.
  ///
  /// In ru, this message translates to:
  /// **'Фото, видео и голосовые открываются только участникам переписки и хранятся год'**
  String get chatFileSecurity;

  /// No description provided for @playVoice.
  ///
  /// In ru, this message translates to:
  /// **'Прослушать голосовое'**
  String get playVoice;

  /// No description provided for @pauseVoice.
  ///
  /// In ru, this message translates to:
  /// **'Пауза'**
  String get pauseVoice;

  /// No description provided for @playVideo.
  ///
  /// In ru, this message translates to:
  /// **'Смотреть видео'**
  String get playVideo;

  /// No description provided for @removeCard.
  ///
  /// In ru, this message translates to:
  /// **'Убрать'**
  String get removeCard;

  /// No description provided for @newChatMessages.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, =1{1 новое сообщение} few{{count} новых сообщения} many{{count} новых сообщений} other{{count} новых сообщений}}'**
  String newChatMessages(int count);

  /// No description provided for @ownerOverview.
  ///
  /// In ru, this message translates to:
  /// **'Обзор'**
  String get ownerOverview;

  /// No description provided for @ownerShops.
  ///
  /// In ru, this message translates to:
  /// **'Магазины'**
  String get ownerShops;

  /// No description provided for @ownerReports.
  ///
  /// In ru, this message translates to:
  /// **'Жалобы'**
  String get ownerReports;

  /// No description provided for @ownerMore.
  ///
  /// In ru, this message translates to:
  /// **'Ещё'**
  String get ownerMore;

  /// No description provided for @statUsers.
  ///
  /// In ru, this message translates to:
  /// **'Пользователи'**
  String get statUsers;

  /// No description provided for @statNewToday.
  ///
  /// In ru, this message translates to:
  /// **'Новых сегодня: {count}'**
  String statNewToday(int count);

  /// No description provided for @statBuyersSellers.
  ///
  /// In ru, this message translates to:
  /// **'Покупателей {buyers} · торговцев {sellers}'**
  String statBuyersSellers(int buyers, int sellers);

  /// No description provided for @subStatePaid.
  ///
  /// In ru, this message translates to:
  /// **'Оплачен'**
  String get subStatePaid;

  /// No description provided for @subStateEnding.
  ///
  /// In ru, this message translates to:
  /// **'Скоро конец оплаты'**
  String get subStateEnding;

  /// No description provided for @subStateGrace.
  ///
  /// In ru, this message translates to:
  /// **'Льготные дни'**
  String get subStateGrace;

  /// No description provided for @subStateExpired.
  ///
  /// In ru, this message translates to:
  /// **'Скрыт: не оплачен'**
  String get subStateExpired;

  /// No description provided for @subStateBlocked.
  ///
  /// In ru, this message translates to:
  /// **'Заблокирован'**
  String get subStateBlocked;

  /// No description provided for @subStatePending.
  ///
  /// In ru, this message translates to:
  /// **'Ждёт торговца'**
  String get subStatePending;

  /// No description provided for @statOrdersToday.
  ///
  /// In ru, this message translates to:
  /// **'Заказов сегодня'**
  String get statOrdersToday;

  /// No description provided for @statOrdersWeek.
  ///
  /// In ru, this message translates to:
  /// **'Заказов за 7 дней'**
  String get statOrdersWeek;

  /// No description provided for @statOrdersMonth.
  ///
  /// In ru, this message translates to:
  /// **'Заказов в этом месяце'**
  String get statOrdersMonth;

  /// No description provided for @statRevenueMonth.
  ///
  /// In ru, this message translates to:
  /// **'Подписки в этом месяце'**
  String get statRevenueMonth;

  /// No description provided for @statRevenueLastMonth.
  ///
  /// In ru, this message translates to:
  /// **'В прошлом месяце: {amount}'**
  String statRevenueLastMonth(String amount);

  /// No description provided for @statDeliveredMonth.
  ///
  /// In ru, this message translates to:
  /// **'Выдано покупателям в этом месяце на {amount}'**
  String statDeliveredMonth(String amount);

  /// No description provided for @ordersByDayTitle.
  ///
  /// In ru, this message translates to:
  /// **'Заказы за 14 дней'**
  String get ordersByDayTitle;

  /// No description provided for @revenueByMonthTitle.
  ///
  /// In ru, this message translates to:
  /// **'Доход от подписок по месяцам'**
  String get revenueByMonthTitle;

  /// No description provided for @reportsWaiting.
  ///
  /// In ru, this message translates to:
  /// **'Жалобы ждут решения: {count}'**
  String reportsWaiting(int count);

  /// No description provided for @shopsToPay.
  ///
  /// In ru, this message translates to:
  /// **'Магазинам пора платить: {count}'**
  String shopsToPay(int count);

  /// No description provided for @shopsToPayHint.
  ///
  /// In ru, this message translates to:
  /// **'Скоро конец оплаты или уже льготные дни'**
  String get shopsToPayHint;

  /// No description provided for @noReports.
  ///
  /// In ru, this message translates to:
  /// **'Новых жалоб нет'**
  String get noReports;

  /// No description provided for @searchShops.
  ///
  /// In ru, this message translates to:
  /// **'Магазин, торговец или телефон'**
  String get searchShops;

  /// No description provided for @shopsEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Магазинов не найдено'**
  String get shopsEmpty;

  /// No description provided for @founderBadge.
  ///
  /// In ru, this message translates to:
  /// **'Основатель'**
  String get founderBadge;

  /// No description provided for @productsOfLimit.
  ///
  /// In ru, this message translates to:
  /// **'Товаров: {count} из {limit}'**
  String productsOfLimit(int count, int limit);

  /// No description provided for @noLimit.
  ///
  /// In ru, this message translates to:
  /// **'без лимита'**
  String get noLimit;

  /// No description provided for @perMonth.
  ///
  /// In ru, this message translates to:
  /// **'{price} в месяц'**
  String perMonth(String price);

  /// No description provided for @acceptPayment.
  ///
  /// In ru, this message translates to:
  /// **'Принять оплату'**
  String get acceptPayment;

  /// No description provided for @paymentPlan.
  ///
  /// In ru, this message translates to:
  /// **'Тариф'**
  String get paymentPlan;

  /// No description provided for @paymentMonths.
  ///
  /// In ru, this message translates to:
  /// **'Месяцев'**
  String get paymentMonths;

  /// No description provided for @paymentAmount.
  ///
  /// In ru, this message translates to:
  /// **'Получено, TMT'**
  String get paymentAmount;

  /// No description provided for @paymentCash.
  ///
  /// In ru, this message translates to:
  /// **'Наличные'**
  String get paymentCash;

  /// No description provided for @paymentTransfer.
  ///
  /// In ru, this message translates to:
  /// **'Перевод'**
  String get paymentTransfer;

  /// No description provided for @paymentNewUntil.
  ///
  /// In ru, this message translates to:
  /// **'Будет оплачено до {date}'**
  String paymentNewUntil(String date);

  /// No description provided for @paymentSaved.
  ///
  /// In ru, this message translates to:
  /// **'Оплата записана'**
  String get paymentSaved;

  /// No description provided for @paymentHistory.
  ///
  /// In ru, this message translates to:
  /// **'История оплат'**
  String get paymentHistory;

  /// No description provided for @paymentsEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Оплат ещё не было'**
  String get paymentsEmpty;

  /// No description provided for @cancelPayment.
  ///
  /// In ru, this message translates to:
  /// **'Отменить оплату'**
  String get cancelPayment;

  /// No description provided for @cancelPaymentQuestion.
  ///
  /// In ru, this message translates to:
  /// **'Отменить эту оплату?'**
  String get cancelPaymentQuestion;

  /// No description provided for @cancelPaymentText.
  ///
  /// In ru, this message translates to:
  /// **'Срок оплаты вернётся к прежнему. Так исправляют ошибку в записи.'**
  String get cancelPaymentText;

  /// No description provided for @paymentCancelled.
  ///
  /// In ru, this message translates to:
  /// **'Отменена'**
  String get paymentCancelled;

  /// No description provided for @monthsShort.
  ///
  /// In ru, this message translates to:
  /// **'{count} мес.'**
  String monthsShort(int count);

  /// No description provided for @blockShop.
  ///
  /// In ru, this message translates to:
  /// **'Заблокировать магазин'**
  String get blockShop;

  /// No description provided for @unblockShop.
  ///
  /// In ru, this message translates to:
  /// **'Разблокировать магазин'**
  String get unblockShop;

  /// No description provided for @blockShopQuestion.
  ///
  /// In ru, this message translates to:
  /// **'Заблокировать магазин?'**
  String get blockShopQuestion;

  /// No description provided for @blockShopText.
  ///
  /// In ru, this message translates to:
  /// **'Магазин сразу исчезнет из каталога. Товары и заказы сохранятся, торговец увидит, что магазин заблокирован.'**
  String get blockShopText;

  /// No description provided for @changePlan.
  ///
  /// In ru, this message translates to:
  /// **'Сменить тариф без оплаты'**
  String get changePlan;

  /// No description provided for @founderPrice.
  ///
  /// In ru, this message translates to:
  /// **'Цена основателя'**
  String get founderPrice;

  /// No description provided for @founderHint.
  ///
  /// In ru, this message translates to:
  /// **'Первые торговцы: {price} в месяц первые {months} мес. Занято мест: {used} из {slots}'**
  String founderHint(String price, int months, int used, int slots);

  /// No description provided for @shopOwner.
  ///
  /// In ru, this message translates to:
  /// **'Торговец'**
  String get shopOwner;

  /// No description provided for @openShopPage.
  ///
  /// In ru, this message translates to:
  /// **'Открыть страницу магазина'**
  String get openShopPage;

  /// No description provided for @reportsOpen.
  ///
  /// In ru, this message translates to:
  /// **'Открытые'**
  String get reportsOpen;

  /// No description provided for @reportsClosed.
  ///
  /// In ru, this message translates to:
  /// **'Решённые'**
  String get reportsClosed;

  /// No description provided for @reportAboutProduct.
  ///
  /// In ru, this message translates to:
  /// **'Товар'**
  String get reportAboutProduct;

  /// No description provided for @reportAboutShop.
  ///
  /// In ru, this message translates to:
  /// **'Магазин'**
  String get reportAboutShop;

  /// No description provided for @reportAboutMessage.
  ///
  /// In ru, this message translates to:
  /// **'Сообщение в чате'**
  String get reportAboutMessage;

  /// No description provided for @reportAboutChat.
  ///
  /// In ru, this message translates to:
  /// **'Переписка'**
  String get reportAboutChat;

  /// No description provided for @reportAboutUser.
  ///
  /// In ru, this message translates to:
  /// **'Пользователь'**
  String get reportAboutUser;

  /// No description provided for @reportFrom.
  ///
  /// In ru, this message translates to:
  /// **'Пожаловался: {name}'**
  String reportFrom(String name);

  /// No description provided for @reportSame.
  ///
  /// In ru, this message translates to:
  /// **'Жалоб на это: {count}'**
  String reportSame(int count);

  /// No description provided for @reportAgainst.
  ///
  /// In ru, this message translates to:
  /// **'На кого: {name}'**
  String reportAgainst(String name);

  /// No description provided for @reportChatPiece.
  ///
  /// In ru, this message translates to:
  /// **'Отрывок переписки'**
  String get reportChatPiece;

  /// No description provided for @reportChatPrivacy.
  ///
  /// In ru, this message translates to:
  /// **'Видно только сообщение из жалобы и 20 вокруг него. Этот просмотр записан в журнал.'**
  String get reportChatPrivacy;

  /// No description provided for @sideBuyer.
  ///
  /// In ru, this message translates to:
  /// **'Покупатель'**
  String get sideBuyer;

  /// No description provided for @sideShop.
  ///
  /// In ru, this message translates to:
  /// **'Магазин'**
  String get sideShop;

  /// No description provided for @decision.
  ///
  /// In ru, this message translates to:
  /// **'Решение'**
  String get decision;

  /// No description provided for @actionDismiss.
  ///
  /// In ru, this message translates to:
  /// **'Отклонить жалобу'**
  String get actionDismiss;

  /// No description provided for @actionHideProduct.
  ///
  /// In ru, this message translates to:
  /// **'Скрыть товар'**
  String get actionHideProduct;

  /// No description provided for @actionBlockUser.
  ///
  /// In ru, this message translates to:
  /// **'Заблокировать пользователя'**
  String get actionBlockUser;

  /// No description provided for @ownerNoteHint.
  ///
  /// In ru, this message translates to:
  /// **'Заметка или причина (если скрыть товар — её увидит торговец)'**
  String get ownerNoteHint;

  /// No description provided for @resolutionDismissed.
  ///
  /// In ru, this message translates to:
  /// **'Жалоба отклонена'**
  String get resolutionDismissed;

  /// No description provided for @resolutionProductHidden.
  ///
  /// In ru, this message translates to:
  /// **'Товар скрыт'**
  String get resolutionProductHidden;

  /// No description provided for @resolutionShopBlocked.
  ///
  /// In ru, this message translates to:
  /// **'Магазин заблокирован'**
  String get resolutionShopBlocked;

  /// No description provided for @resolutionUserBlocked.
  ///
  /// In ru, this message translates to:
  /// **'Пользователь заблокирован'**
  String get resolutionUserBlocked;

  /// No description provided for @blockUserQuestion.
  ///
  /// In ru, this message translates to:
  /// **'Заблокировать {name}?'**
  String blockUserQuestion(String name);

  /// No description provided for @blockUserText.
  ///
  /// In ru, this message translates to:
  /// **'Человек сразу выйдет из приложения на всех телефонах и не сможет войти, пока вы не разблокируете.'**
  String get blockUserText;

  /// No description provided for @reportGone.
  ///
  /// In ru, this message translates to:
  /// **'Этого уже нет: удалено'**
  String get reportGone;

  /// No description provided for @hiddenProducts.
  ///
  /// In ru, this message translates to:
  /// **'Скрытые товары'**
  String get hiddenProducts;

  /// No description provided for @hiddenProductsEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Скрытых товаров нет'**
  String get hiddenProductsEmpty;

  /// No description provided for @unhideProduct.
  ///
  /// In ru, this message translates to:
  /// **'Вернуть в каталог'**
  String get unhideProduct;

  /// No description provided for @ownerPlans.
  ///
  /// In ru, this message translates to:
  /// **'Тарифы'**
  String get ownerPlans;

  /// No description provided for @ownerSettings.
  ///
  /// In ru, this message translates to:
  /// **'Настройки площадки'**
  String get ownerSettings;

  /// No description provided for @ownerBanners.
  ///
  /// In ru, this message translates to:
  /// **'Баннеры на главной'**
  String get ownerBanners;

  /// No description provided for @planPrice.
  ///
  /// In ru, this message translates to:
  /// **'Цена в месяц, TMT'**
  String get planPrice;

  /// No description provided for @planLimit.
  ///
  /// In ru, this message translates to:
  /// **'Лимит товаров'**
  String get planLimit;

  /// No description provided for @planUnlimited.
  ///
  /// In ru, this message translates to:
  /// **'Без лимита товаров'**
  String get planUnlimited;

  /// No description provided for @planPriority.
  ///
  /// In ru, this message translates to:
  /// **'Первым в каталоге'**
  String get planPriority;

  /// No description provided for @planActive.
  ///
  /// In ru, this message translates to:
  /// **'Тариф доступен'**
  String get planActive;

  /// No description provided for @nameRu.
  ///
  /// In ru, this message translates to:
  /// **'Название по-русски'**
  String get nameRu;

  /// No description provided for @nameTk.
  ///
  /// In ru, this message translates to:
  /// **'Название по-туркменски'**
  String get nameTk;

  /// No description provided for @settingGraceDays.
  ///
  /// In ru, this message translates to:
  /// **'Льготные дни после конца оплаты'**
  String get settingGraceDays;

  /// No description provided for @settingReminderDays.
  ///
  /// In ru, this message translates to:
  /// **'Напоминать за столько дней'**
  String get settingReminderDays;

  /// No description provided for @settingTrialDays.
  ///
  /// In ru, this message translates to:
  /// **'Бесплатный пробный период, дней'**
  String get settingTrialDays;

  /// No description provided for @settingFounderPrice.
  ///
  /// In ru, this message translates to:
  /// **'Цена основателя, TMT в месяц'**
  String get settingFounderPrice;

  /// No description provided for @settingFounderMonths.
  ///
  /// In ru, this message translates to:
  /// **'Цена основателя действует, месяцев'**
  String get settingFounderMonths;

  /// No description provided for @settingFounderSlots.
  ///
  /// In ru, this message translates to:
  /// **'Мест для основателей'**
  String get settingFounderSlots;

  /// No description provided for @settingsHint.
  ///
  /// In ru, this message translates to:
  /// **'Новые значения действуют сразу для всех магазинов'**
  String get settingsHint;

  /// No description provided for @addCategory.
  ///
  /// In ru, this message translates to:
  /// **'Новая категория'**
  String get addCategory;

  /// No description provided for @categoryIcon.
  ///
  /// In ru, this message translates to:
  /// **'Значок'**
  String get categoryIcon;

  /// No description provided for @categoryHiddenLabel.
  ///
  /// In ru, this message translates to:
  /// **'Скрыта'**
  String get categoryHiddenLabel;

  /// No description provided for @categoryHideHint.
  ///
  /// In ru, this message translates to:
  /// **'Скрытую категорию не видят покупатели, и её нельзя выбрать для новых товаров. Старые товары остаются в продаже.'**
  String get categoryHideHint;

  /// No description provided for @deleteCategoryQuestion.
  ///
  /// In ru, this message translates to:
  /// **'Удалить категорию?'**
  String get deleteCategoryQuestion;

  /// No description provided for @addBanner.
  ///
  /// In ru, this message translates to:
  /// **'Добавить баннер'**
  String get addBanner;

  /// No description provided for @bannerHint.
  ///
  /// In ru, this message translates to:
  /// **'Картинка обрежется по центру до 2:1 — лучше всего 1200×600.'**
  String get bannerHint;

  /// No description provided for @bannerLink.
  ///
  /// In ru, this message translates to:
  /// **'Куда ведёт'**
  String get bannerLink;

  /// No description provided for @bannerLinkNone.
  ///
  /// In ru, this message translates to:
  /// **'Никуда'**
  String get bannerLinkNone;

  /// No description provided for @bannerLinkShop.
  ///
  /// In ru, this message translates to:
  /// **'В магазин'**
  String get bannerLinkShop;

  /// No description provided for @bannerLinkCategory.
  ///
  /// In ru, this message translates to:
  /// **'В категорию'**
  String get bannerLinkCategory;

  /// No description provided for @bannerTitleField.
  ///
  /// In ru, this message translates to:
  /// **'Подпись (необязательно)'**
  String get bannerTitleField;

  /// No description provided for @bannerLinkBroken.
  ///
  /// In ru, this message translates to:
  /// **'Магазин или категория скрыты — покупатели этот баннер не видят'**
  String get bannerLinkBroken;

  /// No description provided for @bannerOff.
  ///
  /// In ru, this message translates to:
  /// **'Выключен'**
  String get bannerOff;

  /// No description provided for @bannersEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Своих баннеров нет — на главной показываются стандартные'**
  String get bannersEmpty;

  /// No description provided for @deleteBannerQuestion.
  ///
  /// In ru, this message translates to:
  /// **'Удалить баннер?'**
  String get deleteBannerQuestion;

  /// No description provided for @chooseShop.
  ///
  /// In ru, this message translates to:
  /// **'Выберите магазин'**
  String get chooseShop;

  /// No description provided for @chooseCategory.
  ///
  /// In ru, this message translates to:
  /// **'Выберите категорию'**
  String get chooseCategory;

  /// No description provided for @choosePicture.
  ///
  /// In ru, this message translates to:
  /// **'Выбрать картинку'**
  String get choosePicture;

  /// No description provided for @moveUp.
  ///
  /// In ru, this message translates to:
  /// **'Выше'**
  String get moveUp;

  /// No description provided for @moveDown.
  ///
  /// In ru, this message translates to:
  /// **'Ниже'**
  String get moveDown;

  /// No description provided for @searchUsers.
  ///
  /// In ru, this message translates to:
  /// **'Имя или телефон'**
  String get searchUsers;

  /// No description provided for @usersEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Никого не найдено'**
  String get usersEmpty;

  /// No description provided for @blockAction.
  ///
  /// In ru, this message translates to:
  /// **'Заблокировать'**
  String get blockAction;

  /// No description provided for @unblockAction.
  ///
  /// In ru, this message translates to:
  /// **'Разблокировать'**
  String get unblockAction;

  /// No description provided for @resetPassword.
  ///
  /// In ru, this message translates to:
  /// **'Сбросить пароль'**
  String get resetPassword;

  /// No description provided for @tempPasswordTitle.
  ///
  /// In ru, this message translates to:
  /// **'Временный пароль'**
  String get tempPasswordTitle;

  /// No description provided for @tempPasswordText.
  ///
  /// In ru, this message translates to:
  /// **'Скажите его человеку лично. После входа приложение попросит придумать новый пароль.'**
  String get tempPasswordText;

  /// No description provided for @subGraceTitle.
  ///
  /// In ru, this message translates to:
  /// **'Подписка закончилась'**
  String get subGraceTitle;

  /// No description provided for @subGraceText.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, one{Через {count} день магазин скроется из каталога. Оплатите подписку владельцу площадки.} few{Через {count} дня магазин скроется из каталога. Оплатите подписку владельцу площадки.} other{Через {count} дней магазин скроется из каталога. Оплатите подписку владельцу площадки.}}'**
  String subGraceText(int count);

  /// No description provided for @subExpiredTitle.
  ///
  /// In ru, this message translates to:
  /// **'Магазин скрыт из каталога'**
  String get subExpiredTitle;

  /// No description provided for @subExpiredText.
  ///
  /// In ru, this message translates to:
  /// **'Покупатели его не видят. Товары и заказы сохранены — оплатите подписку, и магазин вернётся.'**
  String get subExpiredText;

  /// No description provided for @subBlockedTitle.
  ///
  /// In ru, this message translates to:
  /// **'Магазин заблокирован'**
  String get subBlockedTitle;

  /// No description provided for @subBlockedText.
  ///
  /// In ru, this message translates to:
  /// **'Владелец площадки заблокировал магазин. Свяжитесь с ним.'**
  String get subBlockedText;

  /// No description provided for @howToPay.
  ///
  /// In ru, this message translates to:
  /// **'Оплата — лично владельцу площадки, наличными или переводом. Он отметит её в приложении, и срок продлится сразу.'**
  String get howToPay;

  /// No description provided for @plansAndPrices.
  ///
  /// In ru, this message translates to:
  /// **'Тарифы и цены'**
  String get plansAndPrices;

  /// No description provided for @limitReached.
  ///
  /// In ru, this message translates to:
  /// **'Достигнут лимит тарифа. Чтобы добавить ещё товары, перейдите на тариф выше.'**
  String get limitReached;

  /// No description provided for @moderatedLabel.
  ///
  /// In ru, this message translates to:
  /// **'Скрыт владельцем площадки'**
  String get moderatedLabel;

  /// No description provided for @moderatedReason.
  ///
  /// In ru, this message translates to:
  /// **'Причина: {reason}'**
  String moderatedReason(String reason);

  /// No description provided for @errPlanLimit.
  ///
  /// In ru, this message translates to:
  /// **'Достигнут лимит товаров вашего тарифа'**
  String get errPlanLimit;

  /// No description provided for @errProductModerated.
  ///
  /// In ru, this message translates to:
  /// **'Этот товар скрыл владелец площадки — показать его снова нельзя'**
  String get errProductModerated;

  /// No description provided for @errFounderSlotsFull.
  ///
  /// In ru, this message translates to:
  /// **'Все места основателей заняты — увеличьте их число в настройках'**
  String get errFounderSlotsFull;

  /// No description provided for @errPaymentNotLatest.
  ///
  /// In ru, this message translates to:
  /// **'Отменить можно только последнюю оплату'**
  String get errPaymentNotLatest;

  /// No description provided for @errReportClosed.
  ///
  /// In ru, this message translates to:
  /// **'Эта жалоба уже решена'**
  String get errReportClosed;

  /// No description provided for @errCategoryInUse.
  ///
  /// In ru, this message translates to:
  /// **'В категории есть товары или баннер — её можно только скрыть'**
  String get errCategoryInUse;

  /// No description provided for @errCannotChangeOwner.
  ///
  /// In ru, this message translates to:
  /// **'Аккаунт владельца меняется только на сервере'**
  String get errCannotChangeOwner;

  /// No description provided for @errValidation.
  ///
  /// In ru, this message translates to:
  /// **'Проверьте введённые данные'**
  String get errValidation;

  /// No description provided for @paymentNoteField.
  ///
  /// In ru, this message translates to:
  /// **'Заметка (необязательно)'**
  String get paymentNoteField;

  /// No description provided for @showAsList.
  ///
  /// In ru, this message translates to:
  /// **'Списком'**
  String get showAsList;

  /// No description provided for @ordersTotal.
  ///
  /// In ru, this message translates to:
  /// **'Заказов: {count}'**
  String ordersTotal(int count);

  /// No description provided for @showMore.
  ///
  /// In ru, this message translates to:
  /// **'Показать ещё'**
  String get showMore;

  /// No description provided for @editAction.
  ///
  /// In ru, this message translates to:
  /// **'Изменить'**
  String get editAction;

  /// No description provided for @done.
  ///
  /// In ru, this message translates to:
  /// **'Готово'**
  String get done;

  /// No description provided for @signInToReport.
  ///
  /// In ru, this message translates to:
  /// **'Войдите, чтобы пожаловаться'**
  String get signInToReport;

  /// No description provided for @reportNoteField.
  ///
  /// In ru, this message translates to:
  /// **'Подробнее (необязательно)'**
  String get reportNoteField;

  /// No description provided for @reviewsTitle.
  ///
  /// In ru, this message translates to:
  /// **'Отзывы'**
  String get reviewsTitle;

  /// No description provided for @rateOrder.
  ///
  /// In ru, this message translates to:
  /// **'Оценить заказ'**
  String get rateOrder;

  /// No description provided for @yourReview.
  ///
  /// In ru, this message translates to:
  /// **'Ваш отзыв'**
  String get yourReview;

  /// No description provided for @reviewTextHint.
  ///
  /// In ru, this message translates to:
  /// **'Что понравилось или нет? (необязательно)'**
  String get reviewTextHint;

  /// No description provided for @reviewSend.
  ///
  /// In ru, this message translates to:
  /// **'Отправить отзыв'**
  String get reviewSend;

  /// No description provided for @reviewSaved.
  ///
  /// In ru, this message translates to:
  /// **'Спасибо! Отзыв опубликован'**
  String get reviewSaved;

  /// No description provided for @editReview.
  ///
  /// In ru, this message translates to:
  /// **'Изменить отзыв'**
  String get editReview;

  /// No description provided for @reviewLockedHint.
  ///
  /// In ru, this message translates to:
  /// **'Магазин ответил — отзыв больше не меняется'**
  String get reviewLockedHint;

  /// No description provided for @shopReply.
  ///
  /// In ru, this message translates to:
  /// **'Ответ магазина'**
  String get shopReply;

  /// No description provided for @replyAction.
  ///
  /// In ru, this message translates to:
  /// **'Ответить'**
  String get replyAction;

  /// No description provided for @replyHint.
  ///
  /// In ru, this message translates to:
  /// **'Ваш ответ покупателю (его увидят все)'**
  String get replyHint;

  /// No description provided for @replyOnce.
  ///
  /// In ru, this message translates to:
  /// **'Ответить можно один раз'**
  String get replyOnce;

  /// No description provided for @replySent.
  ///
  /// In ru, this message translates to:
  /// **'Ответ опубликован'**
  String get replySent;

  /// No description provided for @allReviews.
  ///
  /// In ru, this message translates to:
  /// **'Все отзывы ({count})'**
  String allReviews(int count);

  /// No description provided for @reviewsEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Отзывов пока нет'**
  String get reviewsEmpty;

  /// No description provided for @reviewEdited.
  ///
  /// In ru, this message translates to:
  /// **'изменён'**
  String get reviewEdited;

  /// No description provided for @reviewsWaiting.
  ///
  /// In ru, this message translates to:
  /// **'Ждут ответа: {count}'**
  String reviewsWaiting(int count);

  /// No description provided for @starsLabel.
  ///
  /// In ru, this message translates to:
  /// **'Оценка: {count} из 5'**
  String starsLabel(int count);

  /// No description provided for @reviewOrder.
  ///
  /// In ru, this message translates to:
  /// **'Заказ: {items}'**
  String reviewOrder(String items);

  /// No description provided for @reviewWithin30.
  ///
  /// In ru, this message translates to:
  /// **'Оценить можно в течение 30 дней после выдачи'**
  String get reviewWithin30;

  /// No description provided for @errReviewNotAllowed.
  ///
  /// In ru, this message translates to:
  /// **'Отзыв можно оставить после выдачи заказа, в течение 30 дней'**
  String get errReviewNotAllowed;

  /// No description provided for @errReviewLocked.
  ///
  /// In ru, this message translates to:
  /// **'Магазин уже ответил — отзыв больше не меняется'**
  String get errReviewLocked;

  /// No description provided for @errAlreadyReplied.
  ///
  /// In ru, this message translates to:
  /// **'На этот отзыв уже есть ответ'**
  String get errAlreadyReplied;

  /// No description provided for @reportAboutReview.
  ///
  /// In ru, this message translates to:
  /// **'Отзыв'**
  String get reportAboutReview;

  /// No description provided for @actionHideReview.
  ///
  /// In ru, this message translates to:
  /// **'Скрыть отзыв'**
  String get actionHideReview;

  /// No description provided for @resolutionReviewHidden.
  ///
  /// In ru, this message translates to:
  /// **'Отзыв скрыт'**
  String get resolutionReviewHidden;

  /// No description provided for @statOrdersTotal.
  ///
  /// In ru, this message translates to:
  /// **'Заказов всего'**
  String get statOrdersTotal;

  /// No description provided for @sellerRevenueMonth.
  ///
  /// In ru, this message translates to:
  /// **'Выдано за месяц'**
  String get sellerRevenueMonth;

  /// No description provided for @statRating.
  ///
  /// In ru, this message translates to:
  /// **'Рейтинг'**
  String get statRating;

  /// No description provided for @topViewedTitle.
  ///
  /// In ru, this message translates to:
  /// **'Чаще смотрят'**
  String get topViewedTitle;

  /// No description provided for @topOrderedTitle.
  ///
  /// In ru, this message translates to:
  /// **'Чаще заказывают (90 дней)'**
  String get topOrderedTitle;

  /// No description provided for @viewsShort.
  ///
  /// In ru, this message translates to:
  /// **'Просмотров: {count}'**
  String viewsShort(int count);

  /// No description provided for @piecesShort.
  ///
  /// In ru, this message translates to:
  /// **'{count} шт.'**
  String piecesShort(int count);

  /// No description provided for @ordersStatusLine.
  ///
  /// In ru, this message translates to:
  /// **'Новых {fresh} · в работе {work} · выдано {done} · отменено {cancelled}'**
  String ordersStatusLine(int fresh, int work, int done, int cancelled);

  /// No description provided for @ownerBroadcasts.
  ///
  /// In ru, this message translates to:
  /// **'Рассылки'**
  String get ownerBroadcasts;

  /// No description provided for @newBroadcast.
  ///
  /// In ru, this message translates to:
  /// **'Новая рассылка'**
  String get newBroadcast;

  /// No description provided for @broadcastToSellers.
  ///
  /// In ru, this message translates to:
  /// **'Торговцам'**
  String get broadcastToSellers;

  /// No description provided for @broadcastToBuyers.
  ///
  /// In ru, this message translates to:
  /// **'Покупателям'**
  String get broadcastToBuyers;

  /// No description provided for @broadcastTitleField.
  ///
  /// In ru, this message translates to:
  /// **'Заголовок'**
  String get broadcastTitleField;

  /// No description provided for @broadcastBodyField.
  ///
  /// In ru, this message translates to:
  /// **'Текст сообщения'**
  String get broadcastBodyField;

  /// No description provided for @broadcastHint.
  ///
  /// In ru, this message translates to:
  /// **'Придёт push-уведомлением и появится в «Сообщениях площадки». Не чаще раза в день для каждой группы.'**
  String get broadcastHint;

  /// No description provided for @broadcastRecipients.
  ///
  /// In ru, this message translates to:
  /// **'Получат: {count}'**
  String broadcastRecipients(int count);

  /// No description provided for @broadcastNextAt.
  ///
  /// In ru, this message translates to:
  /// **'Следующую этой группе — после {time}'**
  String broadcastNextAt(String time);

  /// No description provided for @broadcastSendQuestion.
  ///
  /// In ru, this message translates to:
  /// **'Отправить {count, plural, one{{count} человеку} other{{count} людям}}?'**
  String broadcastSendQuestion(int count);

  /// No description provided for @broadcastSent.
  ///
  /// In ru, this message translates to:
  /// **'Рассылка отправлена'**
  String get broadcastSent;

  /// No description provided for @broadcastStats.
  ///
  /// In ru, this message translates to:
  /// **'Аккаунтов: {accounts} · push: {pushed}'**
  String broadcastStats(int accounts, int pushed);

  /// No description provided for @broadcastsEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Рассылок ещё не было'**
  String get broadcastsEmpty;

  /// No description provided for @errBroadcastTooSoon.
  ///
  /// In ru, this message translates to:
  /// **'Сегодня этой группе уже отправляли — следующую можно через сутки'**
  String get errBroadcastTooSoon;

  /// No description provided for @announcements.
  ///
  /// In ru, this message translates to:
  /// **'Сообщения площадки'**
  String get announcements;

  /// No description provided for @announcementsEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Сообщений пока нет'**
  String get announcementsEmpty;

  /// No description provided for @announcementNew.
  ///
  /// In ru, this message translates to:
  /// **'Новое'**
  String get announcementNew;

  /// No description provided for @newAnnouncements.
  ///
  /// In ru, this message translates to:
  /// **'Новые сообщения площадки: {count}'**
  String newAnnouncements(int count);

  /// No description provided for @shopLinkTitle.
  ///
  /// In ru, this message translates to:
  /// **'Ссылка и QR-код магазина'**
  String get shopLinkTitle;

  /// No description provided for @shopLinkHint.
  ///
  /// In ru, this message translates to:
  /// **'Покажите QR-код на рынке или отправьте ссылку в соцсетях: она откроет ваш магазин, а без приложения — предложит скачать его.'**
  String get shopLinkHint;

  /// No description provided for @copyLink.
  ///
  /// In ru, this message translates to:
  /// **'Скопировать ссылку'**
  String get copyLink;

  /// No description provided for @shareLink.
  ///
  /// In ru, this message translates to:
  /// **'Поделиться'**
  String get shareLink;

  /// No description provided for @shareShopText.
  ///
  /// In ru, this message translates to:
  /// **'{shop} в Bazar TM: {link}'**
  String shareShopText(String shop, String link);

  /// No description provided for @qrSemantics.
  ///
  /// In ru, this message translates to:
  /// **'QR-код ссылки на магазин'**
  String get qrSemantics;

  /// No description provided for @verifiedHint.
  ///
  /// In ru, this message translates to:
  /// **'Значок виден покупателям у магазина и его товаров'**
  String get verifiedHint;

  /// No description provided for @shopLinkMissing.
  ///
  /// In ru, this message translates to:
  /// **'Ссылка на магазин не найдена'**
  String get shopLinkMissing;

  /// No description provided for @ipLogTitle.
  ///
  /// In ru, this message translates to:
  /// **'IP-адреса и входы'**
  String get ipLogTitle;

  /// No description provided for @ipLogEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Записей пока нет'**
  String get ipLogEmpty;

  /// No description provided for @ipLogHint.
  ///
  /// In ru, this message translates to:
  /// **'Адрес, порт и время каждого входа и заказа. Хранится 12 месяцев. Передавайте только по официальному запросу полиции; каждый просмотр записывается в журнал.'**
  String get ipLogHint;

  /// No description provided for @ipLogCopyAll.
  ///
  /// In ru, this message translates to:
  /// **'Скопировать всё'**
  String get ipLogCopyAll;

  /// No description provided for @ipKindRegister.
  ///
  /// In ru, this message translates to:
  /// **'Регистрация'**
  String get ipKindRegister;

  /// No description provided for @ipKindLogin.
  ///
  /// In ru, this message translates to:
  /// **'Вход по паролю'**
  String get ipKindLogin;

  /// No description provided for @ipKindGoogle.
  ///
  /// In ru, this message translates to:
  /// **'Вход через Google'**
  String get ipKindGoogle;

  /// No description provided for @ipKindRefresh.
  ///
  /// In ru, this message translates to:
  /// **'Новый IP в сессии'**
  String get ipKindRefresh;

  /// No description provided for @ipKindOrder.
  ///
  /// In ru, this message translates to:
  /// **'Заказ'**
  String get ipKindOrder;

  /// No description provided for @dealNotice.
  ///
  /// In ru, this message translates to:
  /// **'Сделка — между вами и торговцем: площадка сама не продаёт товары и не отвечает за сделку. Проверяйте товар при получении и не платите заранее незнакомым.'**
  String get dealNotice;
}

class _AppLocalizationsDelegate extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) => <String>['ru', 'tk'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'ru':
      return AppLocalizationsRu();
    case 'tk':
      return AppLocalizationsTk();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
