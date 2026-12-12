// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Russian (`ru`).
class AppLocalizationsRu extends AppLocalizations {
  AppLocalizationsRu([String locale = 'ru']) : super(locale);

  @override
  String get appName => 'Bazar TM';

  @override
  String get tabHome => 'Главная';

  @override
  String get tabCatalog => 'Каталог';

  @override
  String get tabCart => 'Корзина';

  @override
  String get tabChats => 'Чаты';

  @override
  String get tabProfile => 'Профиль';

  @override
  String get chooseLanguage => 'Выберите язык';

  @override
  String get chooseLanguageHint => 'Язык можно поменять в профиле';

  @override
  String get continueButton => 'Продолжить';

  @override
  String get searchHint => 'Поиск товаров и магазинов';

  @override
  String get bannerTitle1 => 'Новые поступления из Китая';

  @override
  String get bannerText1 => 'Каждую неделю — новые товары от торговцев';

  @override
  String get bannerTitle2 => 'Проверенные торговцы';

  @override
  String get bannerText2 => 'Владелец площадки лично знакомится с каждым';

  @override
  String get bannerTitle3 => 'Оплата при получении';

  @override
  String get bannerText3 => 'Детали заказа обсудите с торговцем в чате';

  @override
  String get categories => 'Категории';

  @override
  String get popularShops => 'Популярные магазины';

  @override
  String get newProducts => 'Новые товары';

  @override
  String get seeAll => 'Все';

  @override
  String get greeting => 'Добро пожаловать';

  @override
  String get productsTab => 'Товары';

  @override
  String get shopsTab => 'Магазины';

  @override
  String get filters => 'Фильтры';

  @override
  String get price => 'Цена, TMT';

  @override
  String get priceFrom => 'от';

  @override
  String get priceTo => 'до';

  @override
  String get allCategories => 'Все категории';

  @override
  String get apply => 'Применить';

  @override
  String get reset => 'Сбросить';

  @override
  String get nothingFound => 'Ничего не найдено';

  @override
  String get nothingFoundHint => 'Измените запрос или фильтры';

  @override
  String foundCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Найдено $count товара',
      many: 'Найдено $count товаров',
      few: 'Найдено $count товара',
      one: 'Найден $count товар',
    );
    return '$_temp0';
  }

  @override
  String inStock(int count) {
    return 'В наличии: $count шт.';
  }

  @override
  String get outOfStock => 'Нет в наличии';

  @override
  String get addToCart => 'В корзину';

  @override
  String get inCart => 'В корзине';

  @override
  String get addedToCart => 'Добавлено в корзину';

  @override
  String get chatWithSeller => 'Написать';

  @override
  String get description => 'Описание';

  @override
  String get color => 'Цвет';

  @override
  String get size => 'Размер';

  @override
  String get openShop => 'В магазин';

  @override
  String get addToFavorites => 'В избранное';

  @override
  String get removeFromFavorites => 'Убрать из избранного';

  @override
  String get report => 'Пожаловаться';

  @override
  String get reportSent => 'Жалоба отправлена владельцу площадки';

  @override
  String reviewsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count отзыва',
      many: '$count отзывов',
      few: '$count отзыва',
      one: '$count отзыв',
    );
    return '$_temp0';
  }

  @override
  String productsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count товара',
      many: '$count товаров',
      few: '$count товара',
      one: '$count товар',
    );
    return '$_temp0';
  }

  @override
  String get workingHours => 'Часы работы';

  @override
  String get address => 'Адрес';

  @override
  String get verifiedSeller => 'Проверенный торговец';

  @override
  String get aboutShop => 'О магазине';

  @override
  String get cartTitle => 'Корзина';

  @override
  String get cartEmpty => 'Корзина пуста';

  @override
  String get cartEmptyHint => 'Добавьте товары из каталога — заказ оформляется в каждом магазине отдельно';

  @override
  String get goToCatalog => 'Перейти в каталог';

  @override
  String get oneShopNote => 'Заказ оформляется отдельно для каждого магазина';

  @override
  String get total => 'Итого';

  @override
  String get checkout => 'Оформить заказ';

  @override
  String get checkoutTitle => 'Оформление заказа';

  @override
  String get yourName => 'Ваше имя';

  @override
  String get phone => 'Телефон';

  @override
  String get deliveryAddress => 'Адрес доставки';

  @override
  String get comment => 'Комментарий для торговца';

  @override
  String get paymentNote => 'Онлайн-оплаты нет: оплата при получении или переводом. Детали обсудите с торговцем в чате.';

  @override
  String get placeOrder => 'Подтвердить заказ';

  @override
  String get orderPlaced => 'Заказ отправлен торговцу';

  @override
  String orderNumber(String id) {
    return 'Заказ № $id';
  }

  @override
  String get requiredField => 'Заполните это поле';

  @override
  String get invalidPhone => 'Номер в формате +993 6X XXXXXX';

  @override
  String get ordersTitle => 'Мои заказы';

  @override
  String get ordersEmpty => 'Заказов пока нет';

  @override
  String get statusNew => 'Новый';

  @override
  String get statusConfirmed => 'Подтверждён';

  @override
  String get statusShipping => 'В пути';

  @override
  String get statusDelivered => 'Выдан';

  @override
  String get statusCancelled => 'Отменён';

  @override
  String get chatsTitle => 'Чаты';

  @override
  String get chatsEmpty => 'Сообщений пока нет';

  @override
  String get chatsEmptyHint => 'Откройте товар и нажмите «Написать»';

  @override
  String get messageHint => 'Сообщение…';

  @override
  String get typing => 'печатает…';

  @override
  String get online => 'в сети';

  @override
  String get photo => 'Фото';

  @override
  String get voiceMessage => 'Голосовое';

  @override
  String get chatProtected => 'Переписку видите только вы и торговец';

  @override
  String get attach => 'Прикрепить';

  @override
  String get send => 'Отправить';

  @override
  String get recordVoice => 'Записать голосовое';

  @override
  String get profileTitle => 'Профиль';

  @override
  String get guest => 'Гость';

  @override
  String get guestHint => 'Войдите, чтобы оформлять заказы и писать торговцам';

  @override
  String get signIn => 'Войти';

  @override
  String get signInGoogle => 'Войти через Google';

  @override
  String get signInPhone => 'Войти по номеру телефона';

  @override
  String get googleFallbackHint => 'Если Google не открывается, войдите по номеру телефона и паролю';

  @override
  String get password => 'Пароль';

  @override
  String get register => 'Регистрация';

  @override
  String get noAccount => 'Нет аккаунта? Зарегистрируйтесь';

  @override
  String get haveAccount => 'Уже есть аккаунт? Войдите';

  @override
  String get comingSoon => 'Скоро будет доступно';

  @override
  String get favorites => 'Избранное';

  @override
  String get favoritesEmpty => 'В избранном пусто';

  @override
  String get language => 'Язык';

  @override
  String get theme => 'Тема';

  @override
  String get themeSystem => 'Авто';

  @override
  String get themeLight => 'Светлая';

  @override
  String get themeDark => 'Тёмная';

  @override
  String get iAmSeller => 'Я торговец';

  @override
  String get sellerInviteHint => 'Магазины открывает владелец площадки после личной встречи. Введите код приглашения, который он вам дал.';

  @override
  String get inviteCode => 'Код приглашения';

  @override
  String get sellerPanel => 'Панель торговца';

  @override
  String get demoSellerMode => 'Показать панель торговца (демо)';

  @override
  String get privacy => 'Конфиденциальность и правила';

  @override
  String get support => 'Поддержка';

  @override
  String version(String version) {
    return 'Версия $version';
  }

  @override
  String get sellerOverview => 'Обзор';

  @override
  String get subscription => 'Подписка';

  @override
  String paidUntil(String date) {
    return 'Оплачено до $date';
  }

  @override
  String daysLeft(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Осталось $count дня',
      many: 'Осталось $count дней',
      few: 'Осталось $count дня',
      one: 'Остался $count день',
    );
    return '$_temp0';
  }

  @override
  String get subscriptionSoon => 'Подписка скоро закончится — свяжитесь с владельцем площадки';

  @override
  String planName(String name) {
    return 'Тариф «$name»';
  }

  @override
  String get statViews => 'Просмотры';

  @override
  String get statOrders => 'Заказы';

  @override
  String get statRevenue => 'Выручка, TMT';

  @override
  String get statProducts => 'Товары';

  @override
  String get last30Days => 'за 30 дней';

  @override
  String get popularProducts => 'Популярные товары';

  @override
  String get addProduct => 'Добавить товар';

  @override
  String get editProduct => 'Изменить товар';

  @override
  String get productTitle => 'Название';

  @override
  String get stock => 'Остаток, шт.';

  @override
  String get category => 'Категория';

  @override
  String get variants => 'Варианты (цвет, размер)';

  @override
  String get variantsHint => 'Например: красный, синий';

  @override
  String get photosVideo => 'Фото и видео';

  @override
  String get addPhoto => 'Добавить';

  @override
  String get save => 'Сохранить';

  @override
  String get saved => 'Сохранено';

  @override
  String get hidden => 'Скрыт';

  @override
  String get visible => 'В продаже';

  @override
  String get hide => 'Скрыть';

  @override
  String get show => 'Показать';

  @override
  String get delete => 'Удалить';

  @override
  String get deleteProductQuestion => 'Удалить товар?';

  @override
  String get deleteProductText => 'Товар пропадёт из магазина. Это действие нельзя отменить.';

  @override
  String get cancel => 'Отмена';

  @override
  String get sellerOrders => 'Заказы';

  @override
  String get sellerProducts => 'Товары';

  @override
  String get shopProfile => 'Магазин';

  @override
  String get changeStatus => 'Изменить статус';

  @override
  String get customer => 'Покупатель';

  @override
  String get shopName => 'Название магазина';

  @override
  String get shopDescription => 'Описание магазина';

  @override
  String get marketAddress => 'Рынок или адрес';

  @override
  String get legalName => 'Юрлицо или ИП (необязательно)';

  @override
  String get returnPolicy => 'Правила возврата';

  @override
  String get logo => 'Логотип';

  @override
  String get or => 'или';

  @override
  String get forgotPassword => 'Забыли пароль?';

  @override
  String get favoritesEmptyHint => 'Нажмите ♡ на товаре, чтобы сохранить его здесь';

  @override
  String get video => 'Видео';

  @override
  String get openChat => 'Открыть чат';

  @override
  String get orderPlacedHint => 'Торговец подтвердит заказ и напишет вам в чате';

  @override
  String get moreFromShop => 'Ещё в этом магазине';

  @override
  String get productsEmpty => 'Товаров пока нет';

  @override
  String get sort => 'Сортировка';

  @override
  String get sortPopular => 'Популярные';

  @override
  String get sortCheap => 'Сначала дешёвые';

  @override
  String get sortExpensive => 'Сначала дорогие';

  @override
  String get sortNew => 'Сначала новые';

  @override
  String get reportTitle => 'Что не так?';

  @override
  String get reasonFraud => 'Мошенничество';

  @override
  String get reasonProhibited => 'Запрещённый товар';

  @override
  String get reasonWrongInfo => 'Неверное описание или цена';

  @override
  String get reasonOther => 'Другое';

  @override
  String get planTrial => 'Пробный';

  @override
  String get planStart => 'Старт';

  @override
  String get planBusiness => 'Бизнес';

  @override
  String get planPro => 'Про';

  @override
  String get subscriptionActive => 'Подписка активна';

  @override
  String get contactOwner => 'Написать владельцу площадки';

  @override
  String get demoData => 'Демо-режим: тестовые данные';

  @override
  String get markConfirmed => 'Подтвердить заказ';

  @override
  String get markShipping => 'Отправить покупателю';

  @override
  String get markDelivered => 'Отметить: выдан';

  @override
  String get markCancelled => 'Отменить заказ';

  @override
  String get lowStock => 'Осталось мало';

  @override
  String viewsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count просмотра',
      many: '$count просмотров',
      few: '$count просмотра',
      one: '$count просмотр',
    );
    return '$_temp0';
  }

  @override
  String get photoCompressNote => 'Фото сжимаются до 1280 px — так покупатели тратят меньше интернета';

  @override
  String get invalidNumber => 'Введите число';

  @override
  String get hiddenHint => 'Скрытый товар покупатели не видят';

  @override
  String get today => 'Сегодня';

  @override
  String get yesterday => 'Вчера';

  @override
  String get addressHint => 'Город, улица, дом — или «заберу на рынке»';

  @override
  String get optional => 'необязательно';

  @override
  String get newBadge => 'Новинка';

  @override
  String get statistics => 'Статистика';

  @override
  String get signOut => 'Выйти';

  @override
  String get signOutAll => 'Выйти на всех устройствах';

  @override
  String get signOutAllQuestion => 'Выйти на всех устройствах?';

  @override
  String get signOutAllText => 'Понадобится заново войти на каждом телефоне.';

  @override
  String get changePassword => 'Сменить пароль';

  @override
  String get currentPassword => 'Текущий пароль';

  @override
  String get newPassword => 'Новый пароль';

  @override
  String get repeatPassword => 'Повторите пароль';

  @override
  String get passwordsDontMatch => 'Пароли не совпадают';

  @override
  String get passwordRules => 'Не короче 8 символов. Не 12345678 и не номер телефона.';

  @override
  String get passwordChanged => 'Пароль изменён. На других телефонах нужно войти заново.';

  @override
  String get mustChangePassword => 'Вы вошли с временным паролем. Придумайте свой.';

  @override
  String get forgotPasswordText => 'Напишите или позвоните владельцу площадки: он выдаст временный пароль, а потом вы придумаете новый.';

  @override
  String get roleBuyer => 'Покупатель';

  @override
  String get roleSeller => 'Торговец';

  @override
  String get roleOwner => 'Владелец площадки';

  @override
  String get ownerPanel => 'Панель владельца';

  @override
  String get signedIn => 'Вы вошли в аккаунт';

  @override
  String get accountCreated => 'Аккаунт создан';

  @override
  String get sellerActivated => 'Готово! Ваш магазин открыт, первый месяц бесплатно.';

  @override
  String get serverNotConnected => 'Это демо-сборка: сервер ещё не подключён. Вход заработает, когда сервер будет запущен.';

  @override
  String get signInFirst => 'Сначала войдите в аккаунт';

  @override
  String get errInvalidCredentials => 'Неверный номер или пароль';

  @override
  String get errPhoneTaken => 'Этот номер уже зарегистрирован. Войдите с ним.';

  @override
  String get errWeakPassword => 'Слишком простой пароль';

  @override
  String get errTooManyAttempts => 'Слишком много неверных паролей. Попробуйте через 15 минут.';

  @override
  String get errTooManyRequests => 'Слишком много попыток. Подождите немного.';

  @override
  String get errAccountBlocked => 'Аккаунт заблокирован. Свяжитесь с владельцем площадки.';

  @override
  String get errGoogleUnavailable => 'Google сейчас недоступен. Войдите по номеру телефона и паролю.';

  @override
  String get errInviteInvalid => 'Код неверный, уже использован или устарел';

  @override
  String get errAlreadySeller => 'У этого аккаунта уже есть магазин';

  @override
  String get errWrongPassword => 'Текущий пароль неверный';

  @override
  String get errNetwork => 'Нет связи с сервером. Проверьте интернет и попробуйте ещё раз.';

  @override
  String get errSessionExpired => 'Сессия закончилась, войдите снова';

  @override
  String get errUnknown => 'Что-то пошло не так. Попробуйте ещё раз.';

  @override
  String get inviteSeller => 'Пригласить торговца';

  @override
  String get createInvite => 'Создать код';

  @override
  String get inviteCodeHint => 'Передайте код торговцу лично. Код работает один раз и 7 дней.';

  @override
  String get copy => 'Скопировать';

  @override
  String get copied => 'Скопировано';

  @override
  String get invitesTitle => 'Приглашения';

  @override
  String get invitesEmpty => 'Приглашений пока нет';

  @override
  String get inviteActive => 'Действует';

  @override
  String get inviteUsed => 'Использован';

  @override
  String get inviteExpired => 'Истёк';

  @override
  String get inviteRevoked => 'Отменён';

  @override
  String get revokeInvite => 'Отменить код';

  @override
  String validUntil(String date) {
    return 'до $date';
  }

  @override
  String get sellerName => 'Имя торговца';

  @override
  String get sellerPhoneOptional => 'Телефон торговца (необязательно)';

  @override
  String get productPhotos => 'Фото товара';

  @override
  String get photoMain => 'Главное';

  @override
  String get makeMain => 'Сделать главным';

  @override
  String get removePhoto => 'Удалить фото';

  @override
  String get photoFromGallery => 'Из галереи';

  @override
  String get photoFromCamera => 'Снять камерой';

  @override
  String get uploadingPhotos => 'Загружаю фото…';

  @override
  String get statInStock => 'В наличии';

  @override
  String get statHidden => 'Скрыто';

  @override
  String get statNoPhoto => 'Без фото';

  @override
  String get needsAttention => 'Требуют внимания';

  @override
  String get allGood => 'Все товары с фото и в наличии';

  @override
  String get ordersLater => 'Заказы появятся здесь, когда покупатели начнут оформлять их через сервер (день 5).';

  @override
  String get invalidPrice => 'Введите цену, например 1250 или 99,50';

  @override
  String get replace => 'Заменить';

  @override
  String get errFileTooLarge => 'Файл больше 8 МБ';

  @override
  String get errInvalidImage => 'Это не фото. Подойдут JPG, PNG или WebP.';

  @override
  String get errTooManyPhotos => 'Не больше 10 фото на товар';

  @override
  String get errDiskFull => 'На сервере закончилось место. Сообщите владельцу площадки.';

  @override
  String get errShopBlocked => 'Магазин не активен. Свяжитесь с владельцем площадки.';

  @override
  String get errServerUnavailable => 'Сервер временно недоступен. Попробуйте позже.';

  @override
  String get retry => 'Повторить';

  @override
  String get loadError => 'Не удалось загрузить';

  @override
  String get offline => 'Нет подключения к интернету';

  @override
  String get noReviewsYet => 'Пока без отзывов';

  @override
  String get signInForFavorites => 'Войдите, чтобы сохранять избранное';

  @override
  String get showPhone => 'Показать телефон';

  @override
  String get signInForPhone => 'Войдите, чтобы увидеть телефон магазина';

  @override
  String get shopPhone => 'Телефон магазина';

  @override
  String get productUnavailable => 'Товар снят с продажи';

  @override
  String get loadFailed => 'Не удалось загрузить';

  @override
  String get priceMinLabel => 'Цена от, TMT';

  @override
  String get priceMaxLabel => 'Цена до, TMT';

  @override
  String get shopLegalName => 'Юрлицо или ИП';

  @override
  String get signInToOrder => 'Войдите, чтобы оформить заказ';

  @override
  String get signInForOrders => 'Войдите, чтобы видеть свои заказы';

  @override
  String get errProductUnavailable => 'Часть товаров уже не продаётся — они убраны из корзины';

  @override
  String errOutOfStock(int count) {
    return 'Столько нет в наличии: осталось $count шт. Корзина исправлена';
  }

  @override
  String get errOwnShop => 'Нельзя заказать в своём магазине';

  @override
  String get errTooManyOpenOrders => 'Много заказов ждут ответа торговцев. Дождитесь ответа';

  @override
  String get errInvalidStatusChange => 'Заказ уже изменился — данные обновлены';

  @override
  String get errInvalidVariant => 'Выберите цвет и размер заново';

  @override
  String priceChangedNote(String total) {
    return 'Торговец изменил цену: итог заказа $total';
  }

  @override
  String get stockReservedNote => 'Товар отложен для вас, пока торговец не ответит';

  @override
  String get cancelOrderQuestion => 'Отменить заказ?';

  @override
  String get cancelReasonLabel => 'Причина отмены';

  @override
  String get cancelReasonOptional => 'Причина (необязательно)';

  @override
  String get cancelReasonShopHint => 'Покупатель увидит причину';

  @override
  String get keepOrder => 'Не отменять';

  @override
  String get orderHistory => 'История заказа';

  @override
  String get cancelledByBuyer => 'Отменён покупателем';

  @override
  String get cancelledByShop => 'Отменён магазином';

  @override
  String get byBuyer => 'покупатель';

  @override
  String get byShop => 'магазин';

  @override
  String newOrdersNotice(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count новых заказа в вашем магазине',
      many: '$count новых заказов в вашем магазине',
      few: '$count новых заказа в вашем магазине',
      one: 'Новый заказ в вашем магазине',
    );
    return '$_temp0';
  }

  @override
  String get openAction => 'Открыть';

  @override
  String get filterActive => 'В работе';

  @override
  String get filterAll => 'Все';

  @override
  String waitingOrders(int count) {
    return 'Ждут ответа: $count';
  }

  @override
  String get answerBuyersHint => 'Подтвердите заказ или напишите покупателю в чате';

  @override
  String get deliveryContact => 'Куда и кому';

  @override
  String get typingNow => 'печатает…';

  @override
  String get connecting => 'Подключение…';

  @override
  String get waitingForNetwork => 'Нет связи — отправим, когда появится';

  @override
  String get messageFailed => 'Не отправлено';

  @override
  String get sending => 'Отправляется…';

  @override
  String uploadingPercent(int percent) {
    return 'Загрузка $percent%';
  }

  @override
  String get fileDeleted => 'Файл удалён: файлы чатов хранятся год';

  @override
  String get aboutProduct => 'О товаре';

  @override
  String get aboutOrder => 'О заказе';

  @override
  String get notForSale => 'Нет в продаже';

  @override
  String get blockedByMe => 'Вы заблокировали этот диалог';

  @override
  String get blockedByPeer => 'Собеседник ограничил переписку';

  @override
  String get shopBlockedChat => 'Магазин заблокирован площадкой: переписка недоступна';

  @override
  String get blockChat => 'Заблокировать';

  @override
  String get unblockChat => 'Разблокировать';

  @override
  String get blockChatQuestion => 'Заблокировать диалог?';

  @override
  String get blockChatHint => 'Никто из вас не сможет писать, пока вы не разблокируете.';

  @override
  String get reasonSpam => 'Спам или реклама';

  @override
  String get reasonRude => 'Оскорбления';

  @override
  String get takePhoto => 'Снять фото';

  @override
  String get pickPhoto => 'Фото из галереи';

  @override
  String get recordVideo => 'Снять видео';

  @override
  String get pickVideo => 'Видео из галереи';

  @override
  String get compressingVideo => 'Сжимаем видео…';

  @override
  String get videoTooBig => 'Видео больше 30 МБ — снимите покороче';

  @override
  String get recordingVoice => 'Запись';

  @override
  String get micPermission => 'Разрешите приложению микрофон в настройках телефона';

  @override
  String get voiceOnPhoneOnly => 'Голосовые записываются в приложении на телефоне';

  @override
  String get writeToBuyer => 'Написать покупателю';

  @override
  String get signInToChat => 'Войдите, чтобы написать торговцу';

  @override
  String get errChatBlocked => 'Переписка в этом диалоге заблокирована';

  @override
  String get errInvalidMedia => 'Этот файл не подходит: нужны фото, видео MP4 или голосовое';

  @override
  String get errFileMissing => 'Файла больше нет на телефоне';

  @override
  String get fileTooBig => 'Файл слишком большой';

  @override
  String get chatsAsShop => 'Покупатели';

  @override
  String get chatsAsBuyer => 'Покупки';

  @override
  String get pushOffHint => 'Включите уведомления, чтобы не пропускать сообщения и заказы';

  @override
  String get enableAction => 'Включить';

  @override
  String get chatFileSecurity => 'Фото, видео и голосовые открываются только участникам переписки и хранятся год';

  @override
  String get playVoice => 'Прослушать голосовое';

  @override
  String get pauseVoice => 'Пауза';

  @override
  String get playVideo => 'Смотреть видео';

  @override
  String get removeCard => 'Убрать';

  @override
  String newChatMessages(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count новых сообщений',
      many: '$count новых сообщений',
      few: '$count новых сообщения',
      one: '1 новое сообщение',
    );
    return '$_temp0';
  }

  @override
  String get ownerOverview => 'Обзор';

  @override
  String get ownerShops => 'Магазины';

  @override
  String get ownerReports => 'Жалобы';

  @override
  String get ownerMore => 'Ещё';

  @override
  String get statUsers => 'Пользователи';

  @override
  String statNewToday(int count) {
    return 'Новых сегодня: $count';
  }

  @override
  String statBuyersSellers(int buyers, int sellers) {
    return 'Покупателей $buyers · торговцев $sellers';
  }

  @override
  String get subStatePaid => 'Оплачен';

  @override
  String get subStateEnding => 'Скоро конец оплаты';

  @override
  String get subStateGrace => 'Льготные дни';

  @override
  String get subStateExpired => 'Скрыт: не оплачен';

  @override
  String get subStateBlocked => 'Заблокирован';

  @override
  String get subStatePending => 'Ждёт торговца';

  @override
  String get statOrdersToday => 'Заказов сегодня';

  @override
  String get statOrdersWeek => 'Заказов за 7 дней';

  @override
  String get statOrdersMonth => 'Заказов в этом месяце';

  @override
  String get statRevenueMonth => 'Подписки в этом месяце';

  @override
  String statRevenueLastMonth(String amount) {
    return 'В прошлом месяце: $amount';
  }

  @override
  String statDeliveredMonth(String amount) {
    return 'Выдано покупателям в этом месяце на $amount';
  }

  @override
  String get ordersByDayTitle => 'Заказы за 14 дней';

  @override
  String get revenueByMonthTitle => 'Доход от подписок по месяцам';

  @override
  String reportsWaiting(int count) {
    return 'Жалобы ждут решения: $count';
  }

  @override
  String shopsToPay(int count) {
    return 'Магазинам пора платить: $count';
  }

  @override
  String get shopsToPayHint => 'Скоро конец оплаты или уже льготные дни';

  @override
  String get noReports => 'Новых жалоб нет';

  @override
  String get searchShops => 'Магазин, торговец или телефон';

  @override
  String get shopsEmpty => 'Магазинов не найдено';

  @override
  String get founderBadge => 'Основатель';

  @override
  String productsOfLimit(int count, int limit) {
    return 'Товаров: $count из $limit';
  }

  @override
  String get noLimit => 'без лимита';

  @override
  String perMonth(String price) {
    return '$price в месяц';
  }

  @override
  String get acceptPayment => 'Принять оплату';

  @override
  String get paymentPlan => 'Тариф';

  @override
  String get paymentMonths => 'Месяцев';

  @override
  String get paymentAmount => 'Получено, TMT';

  @override
  String get paymentCash => 'Наличные';

  @override
  String get paymentTransfer => 'Перевод';

  @override
  String paymentNewUntil(String date) {
    return 'Будет оплачено до $date';
  }

  @override
  String get paymentSaved => 'Оплата записана';

  @override
  String get paymentHistory => 'История оплат';

  @override
  String get paymentsEmpty => 'Оплат ещё не было';

  @override
  String get cancelPayment => 'Отменить оплату';

  @override
  String get cancelPaymentQuestion => 'Отменить эту оплату?';

  @override
  String get cancelPaymentText => 'Срок оплаты вернётся к прежнему. Так исправляют ошибку в записи.';

  @override
  String get paymentCancelled => 'Отменена';

  @override
  String monthsShort(int count) {
    return '$count мес.';
  }

  @override
  String get blockShop => 'Заблокировать магазин';

  @override
  String get unblockShop => 'Разблокировать магазин';

  @override
  String get blockShopQuestion => 'Заблокировать магазин?';

  @override
  String get blockShopText => 'Магазин сразу исчезнет из каталога. Товары и заказы сохранятся, торговец увидит, что магазин заблокирован.';

  @override
  String get changePlan => 'Сменить тариф без оплаты';

  @override
  String get founderPrice => 'Цена основателя';

  @override
  String founderHint(String price, int months, int used, int slots) {
    return 'Первые торговцы: $price в месяц первые $months мес. Занято мест: $used из $slots';
  }

  @override
  String get shopOwner => 'Торговец';

  @override
  String get openShopPage => 'Открыть страницу магазина';

  @override
  String get reportsOpen => 'Открытые';

  @override
  String get reportsClosed => 'Решённые';

  @override
  String get reportAboutProduct => 'Товар';

  @override
  String get reportAboutShop => 'Магазин';

  @override
  String get reportAboutMessage => 'Сообщение в чате';

  @override
  String get reportAboutChat => 'Переписка';

  @override
  String get reportAboutUser => 'Пользователь';

  @override
  String reportFrom(String name) {
    return 'Пожаловался: $name';
  }

  @override
  String reportSame(int count) {
    return 'Жалоб на это: $count';
  }

  @override
  String reportAgainst(String name) {
    return 'На кого: $name';
  }

  @override
  String get reportChatPiece => 'Отрывок переписки';

  @override
  String get reportChatPrivacy => 'Видно только сообщение из жалобы и 20 вокруг него. Этот просмотр записан в журнал.';

  @override
  String get sideBuyer => 'Покупатель';

  @override
  String get sideShop => 'Магазин';

  @override
  String get decision => 'Решение';

  @override
  String get actionDismiss => 'Отклонить жалобу';

  @override
  String get actionHideProduct => 'Скрыть товар';

  @override
  String get actionBlockUser => 'Заблокировать пользователя';

  @override
  String get ownerNoteHint => 'Заметка или причина (если скрыть товар — её увидит торговец)';

  @override
  String get resolutionDismissed => 'Жалоба отклонена';

  @override
  String get resolutionProductHidden => 'Товар скрыт';

  @override
  String get resolutionShopBlocked => 'Магазин заблокирован';

  @override
  String get resolutionUserBlocked => 'Пользователь заблокирован';

  @override
  String blockUserQuestion(String name) {
    return 'Заблокировать $name?';
  }

  @override
  String get blockUserText => 'Человек сразу выйдет из приложения на всех телефонах и не сможет войти, пока вы не разблокируете.';

  @override
  String get reportGone => 'Этого уже нет: удалено';

  @override
  String get hiddenProducts => 'Скрытые товары';

  @override
  String get hiddenProductsEmpty => 'Скрытых товаров нет';

  @override
  String get unhideProduct => 'Вернуть в каталог';

  @override
  String get ownerPlans => 'Тарифы';

  @override
  String get ownerSettings => 'Настройки площадки';

  @override
  String get ownerBanners => 'Баннеры на главной';

  @override
  String get planPrice => 'Цена в месяц, TMT';

  @override
  String get planLimit => 'Лимит товаров';

  @override
  String get planUnlimited => 'Без лимита товаров';

  @override
  String get planPriority => 'Первым в каталоге';

  @override
  String get planActive => 'Тариф доступен';

  @override
  String get nameRu => 'Название по-русски';

  @override
  String get nameTk => 'Название по-туркменски';

  @override
  String get settingGraceDays => 'Льготные дни после конца оплаты';

  @override
  String get settingReminderDays => 'Напоминать за столько дней';

  @override
  String get settingTrialDays => 'Бесплатный пробный период, дней';

  @override
  String get settingFounderPrice => 'Цена основателя, TMT в месяц';

  @override
  String get settingFounderMonths => 'Цена основателя действует, месяцев';

  @override
  String get settingFounderSlots => 'Мест для основателей';

  @override
  String get settingsHint => 'Новые значения действуют сразу для всех магазинов';

  @override
  String get addCategory => 'Новая категория';

  @override
  String get categoryIcon => 'Значок';

  @override
  String get categoryHiddenLabel => 'Скрыта';

  @override
  String get categoryHideHint =>
      'Скрытую категорию не видят покупатели, и её нельзя выбрать для новых товаров. Старые товары остаются в продаже.';

  @override
  String get deleteCategoryQuestion => 'Удалить категорию?';

  @override
  String get addBanner => 'Добавить баннер';

  @override
  String get bannerHint => 'Картинка обрежется по центру до 2:1 — лучше всего 1200×600.';

  @override
  String get bannerLink => 'Куда ведёт';

  @override
  String get bannerLinkNone => 'Никуда';

  @override
  String get bannerLinkShop => 'В магазин';

  @override
  String get bannerLinkCategory => 'В категорию';

  @override
  String get bannerTitleField => 'Подпись (необязательно)';

  @override
  String get bannerLinkBroken => 'Магазин или категория скрыты — покупатели этот баннер не видят';

  @override
  String get bannerOff => 'Выключен';

  @override
  String get bannersEmpty => 'Своих баннеров нет — на главной показываются стандартные';

  @override
  String get deleteBannerQuestion => 'Удалить баннер?';

  @override
  String get chooseShop => 'Выберите магазин';

  @override
  String get chooseCategory => 'Выберите категорию';

  @override
  String get choosePicture => 'Выбрать картинку';

  @override
  String get moveUp => 'Выше';

  @override
  String get moveDown => 'Ниже';

  @override
  String get searchUsers => 'Имя или телефон';

  @override
  String get usersEmpty => 'Никого не найдено';

  @override
  String get blockAction => 'Заблокировать';

  @override
  String get unblockAction => 'Разблокировать';

  @override
  String get resetPassword => 'Сбросить пароль';

  @override
  String get tempPasswordTitle => 'Временный пароль';

  @override
  String get tempPasswordText => 'Скажите его человеку лично. После входа приложение попросит придумать новый пароль.';

  @override
  String get subGraceTitle => 'Подписка закончилась';

  @override
  String subGraceText(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Через $count дней магазин скроется из каталога. Оплатите подписку владельцу площадки.',
      few: 'Через $count дня магазин скроется из каталога. Оплатите подписку владельцу площадки.',
      one: 'Через $count день магазин скроется из каталога. Оплатите подписку владельцу площадки.',
    );
    return '$_temp0';
  }

  @override
  String get subExpiredTitle => 'Магазин скрыт из каталога';

  @override
  String get subExpiredText => 'Покупатели его не видят. Товары и заказы сохранены — оплатите подписку, и магазин вернётся.';

  @override
  String get subBlockedTitle => 'Магазин заблокирован';

  @override
  String get subBlockedText => 'Владелец площадки заблокировал магазин. Свяжитесь с ним.';

  @override
  String get howToPay => 'Оплата — лично владельцу площадки, наличными или переводом. Он отметит её в приложении, и срок продлится сразу.';

  @override
  String get plansAndPrices => 'Тарифы и цены';

  @override
  String get limitReached => 'Достигнут лимит тарифа. Чтобы добавить ещё товары, перейдите на тариф выше.';

  @override
  String get moderatedLabel => 'Скрыт владельцем площадки';

  @override
  String moderatedReason(String reason) {
    return 'Причина: $reason';
  }

  @override
  String get errPlanLimit => 'Достигнут лимит товаров вашего тарифа';

  @override
  String get errProductModerated => 'Этот товар скрыл владелец площадки — показать его снова нельзя';

  @override
  String get errFounderSlotsFull => 'Все места основателей заняты — увеличьте их число в настройках';

  @override
  String get errPaymentNotLatest => 'Отменить можно только последнюю оплату';

  @override
  String get errReportClosed => 'Эта жалоба уже решена';

  @override
  String get errCategoryInUse => 'В категории есть товары или баннер — её можно только скрыть';

  @override
  String get errCannotChangeOwner => 'Аккаунт владельца меняется только на сервере';

  @override
  String get errValidation => 'Проверьте введённые данные';

  @override
  String get paymentNoteField => 'Заметка (необязательно)';

  @override
  String get showAsList => 'Списком';

  @override
  String ordersTotal(int count) {
    return 'Заказов: $count';
  }

  @override
  String get showMore => 'Показать ещё';

  @override
  String get editAction => 'Изменить';

  @override
  String get done => 'Готово';

  @override
  String get signInToReport => 'Войдите, чтобы пожаловаться';

  @override
  String get reportNoteField => 'Подробнее (необязательно)';

  @override
  String get reviewsTitle => 'Отзывы';

  @override
  String get rateOrder => 'Оценить заказ';

  @override
  String get yourReview => 'Ваш отзыв';

  @override
  String get reviewTextHint => 'Что понравилось или нет? (необязательно)';

  @override
  String get reviewSend => 'Отправить отзыв';

  @override
  String get reviewSaved => 'Спасибо! Отзыв опубликован';

  @override
  String get editReview => 'Изменить отзыв';

  @override
  String get reviewLockedHint => 'Магазин ответил — отзыв больше не меняется';

  @override
  String get shopReply => 'Ответ магазина';

  @override
  String get replyAction => 'Ответить';

  @override
  String get replyHint => 'Ваш ответ покупателю (его увидят все)';

  @override
  String get replyOnce => 'Ответить можно один раз';

  @override
  String get replySent => 'Ответ опубликован';

  @override
  String allReviews(int count) {
    return 'Все отзывы ($count)';
  }

  @override
  String get reviewsEmpty => 'Отзывов пока нет';

  @override
  String get reviewEdited => 'изменён';

  @override
  String reviewsWaiting(int count) {
    return 'Ждут ответа: $count';
  }

  @override
  String starsLabel(int count) {
    return 'Оценка: $count из 5';
  }

  @override
  String reviewOrder(String items) {
    return 'Заказ: $items';
  }

  @override
  String get reviewWithin30 => 'Оценить можно в течение 30 дней после выдачи';

  @override
  String get errReviewNotAllowed => 'Отзыв можно оставить после выдачи заказа, в течение 30 дней';

  @override
  String get errReviewLocked => 'Магазин уже ответил — отзыв больше не меняется';

  @override
  String get errAlreadyReplied => 'На этот отзыв уже есть ответ';

  @override
  String get reportAboutReview => 'Отзыв';

  @override
  String get actionHideReview => 'Скрыть отзыв';

  @override
  String get resolutionReviewHidden => 'Отзыв скрыт';

  @override
  String get statOrdersTotal => 'Заказов всего';

  @override
  String get sellerRevenueMonth => 'Выдано за месяц';

  @override
  String get statRating => 'Рейтинг';

  @override
  String get topViewedTitle => 'Чаще смотрят';

  @override
  String get topOrderedTitle => 'Чаще заказывают (90 дней)';

  @override
  String viewsShort(int count) {
    return 'Просмотров: $count';
  }

  @override
  String piecesShort(int count) {
    return '$count шт.';
  }

  @override
  String ordersStatusLine(int fresh, int work, int done, int cancelled) {
    return 'Новых $fresh · в работе $work · выдано $done · отменено $cancelled';
  }

  @override
  String get ownerBroadcasts => 'Рассылки';

  @override
  String get newBroadcast => 'Новая рассылка';

  @override
  String get broadcastToSellers => 'Торговцам';

  @override
  String get broadcastToBuyers => 'Покупателям';

  @override
  String get broadcastTitleField => 'Заголовок';

  @override
  String get broadcastBodyField => 'Текст сообщения';

  @override
  String get broadcastHint => 'Придёт push-уведомлением и появится в «Сообщениях площадки». Не чаще раза в день для каждой группы.';

  @override
  String broadcastRecipients(int count) {
    return 'Получат: $count';
  }

  @override
  String broadcastNextAt(String time) {
    return 'Следующую этой группе — после $time';
  }

  @override
  String broadcastSendQuestion(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count людям', one: '$count человеку');
    return 'Отправить $_temp0?';
  }

  @override
  String get broadcastSent => 'Рассылка отправлена';

  @override
  String broadcastStats(int accounts, int pushed) {
    return 'Аккаунтов: $accounts · push: $pushed';
  }

  @override
  String get broadcastsEmpty => 'Рассылок ещё не было';

  @override
  String get errBroadcastTooSoon => 'Сегодня этой группе уже отправляли — следующую можно через сутки';

  @override
  String get announcements => 'Сообщения площадки';

  @override
  String get announcementsEmpty => 'Сообщений пока нет';

  @override
  String get announcementNew => 'Новое';

  @override
  String newAnnouncements(int count) {
    return 'Новые сообщения площадки: $count';
  }

  @override
  String get shopLinkTitle => 'Ссылка и QR-код магазина';

  @override
  String get shopLinkHint =>
      'Покажите QR-код на рынке или отправьте ссылку в соцсетях: она откроет ваш магазин, а без приложения — предложит скачать его.';

  @override
  String get copyLink => 'Скопировать ссылку';

  @override
  String get shareLink => 'Поделиться';

  @override
  String shareShopText(String shop, String link) {
    return '$shop в Bazar TM: $link';
  }

  @override
  String get qrSemantics => 'QR-код ссылки на магазин';

  @override
  String get verifiedHint => 'Значок виден покупателям у магазина и его товаров';

  @override
  String get shopLinkMissing => 'Ссылка на магазин не найдена';

  @override
  String get ipLogTitle => 'IP-адреса и входы';

  @override
  String get ipLogEmpty => 'Записей пока нет';

  @override
  String get ipLogHint =>
      'Адрес, порт и время каждого входа и заказа. Хранится 12 месяцев. Передавайте только по официальному запросу полиции; каждый просмотр записывается в журнал.';

  @override
  String get ipLogCopyAll => 'Скопировать всё';

  @override
  String get ipKindRegister => 'Регистрация';

  @override
  String get ipKindLogin => 'Вход по паролю';

  @override
  String get ipKindGoogle => 'Вход через Google';

  @override
  String get ipKindRefresh => 'Новый IP в сессии';

  @override
  String get ipKindOrder => 'Заказ';

  @override
  String get dealNotice =>
      'Сделка — между вами и торговцем: площадка сама не продаёт товары и не отвечает за сделку. Проверяйте товар при получении и не платите заранее незнакомым.';
}
