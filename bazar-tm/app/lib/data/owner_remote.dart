import 'package:material_ui/material_ui.dart';

import '../core/api/api_client.dart';
import 'chat_remote.dart';
import 'figures.dart';

export 'figures.dart';

enum InviteStatus { active, used, expired, revoked }

class InviteInfo {
  const InviteInfo({
    required this.id,
    required this.sellerName,
    required this.shopName,
    required this.status,
    required this.expiresAt,
    this.sellerPhone,
  });

  factory InviteInfo.fromJson(Map<String, dynamic> j) => InviteInfo(
    id: j['id'] as String,
    sellerName: j['sellerName'] as String,
    sellerPhone: j['sellerPhone'] as String?,
    shopName: j['shopName'] as String,
    status: InviteStatus.values.firstWhere((s) => s.name == j['status'], orElse: () => InviteStatus.expired),
    expiresAt: DateTime.parse(j['expiresAt'] as String).toLocal(),
  );

  final String id;
  final String sellerName;
  final String? sellerPhone;
  final String shopName;
  final InviteStatus status;
  final DateTime expiresAt;
}

/// The owner's seller invites. The code itself comes back only once, right after creating it.
class OwnerInvitesStore extends ChangeNotifier {
  OwnerInvitesStore(this.api);

  final ApiClient api;

  List<InviteInfo> invites = const [];
  bool loading = false;
  Object? error;

  Future<void> load() async {
    loading = true;
    error = null;
    notifyListeners();
    try {
      invites = ((await api.get('/admin/invites'))['items'] as List).map((i) => InviteInfo.fromJson(i as Map<String, dynamic>)).toList();
    } catch (e) {
      error = e;
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  /// Returns the code to give to the trader in person.
  Future<String> create({required String sellerName, String? sellerPhone, required String shopName}) async {
    final res = await api.post('/admin/invites', {
      'sellerName': sellerName,
      if (sellerPhone != null && sellerPhone.isNotEmpty) 'sellerPhone': sellerPhone,
      'shopName': shopName,
    });
    invites = [InviteInfo.fromJson(res['invite'] as Map<String, dynamic>), ...invites];
    notifyListeners();
    return res['code'] as String;
  }

  Future<void> revoke(InviteInfo invite) async {
    await api.post('/admin/invites/${invite.id}/revoke');
    await load();
  }
}

// ---- tariffs and paying ------------------------------------------------------------------------

DateTime? _date(Object? v) => v == null ? null : DateTime.parse(v as String).toLocal();
double _money(Object? v) => (v as num? ?? 0).toDouble();
int _int(Object? v) => (v as num? ?? 0).toInt();

/// A tariff (spec, section 9). Prices live on the server; the owner changes them.
@immutable
class PlanInfo {
  const PlanInfo({
    required this.id,
    required this.nameRu,
    required this.nameTk,
    required this.price,
    this.productLimit,
    this.priority = false,
    this.isActive = true,
  });

  factory PlanInfo.fromJson(Map<String, dynamic> j) => PlanInfo(
    id: j['id'] as String,
    nameRu: j['nameRu'] as String,
    nameTk: j['nameTk'] as String,
    price: _money(j['price']),
    productLimit: (j['productLimit'] as num?)?.toInt(),
    priority: j['priority'] as bool? ?? false,
    isActive: j['isActive'] as bool? ?? true,
  );

  final String id;
  final String nameRu;
  final String nameTk;

  /// Manat a month.
  final double price;

  /// Null: no limit.
  final int? productLimit;

  /// The shop's goods come first in the catalog ("Pro").
  final bool priority;
  final bool isActive;

  String name(Locale locale) => locale.languageCode == 'tk' ? nameTk : nameRu;
}

/// Where a shop stands with paying. [grace]: the paid period ended, the shop is still shown for
/// a few days (owner's decision of day 7: 3 days) and the seller sees a red warning.
enum SubscriptionState { pending, blocked, paid, ending, grace, expired }

@immutable
class SubscriptionInfo {
  const SubscriptionInfo({required this.state, this.paidUntil, this.daysLeft, this.hiddenFrom});

  factory SubscriptionInfo.fromJson(Map<String, dynamic> j) => SubscriptionInfo(
    state: SubscriptionState.values.firstWhere((s) => s.name == j['state'], orElse: () => SubscriptionState.expired),
    paidUntil: _date(j['paidUntil']),
    daysLeft: (j['daysLeft'] as num?)?.toInt(),
    hiddenFrom: _date(j['hiddenFrom']),
  );

  final SubscriptionState state;
  final DateTime? paidUntil;

  /// While paid: days left; in the grace days: days until the shop is hidden.
  final int? daysLeft;

  /// The end of the grace days: the shop leaves the catalog then.
  final DateTime? hiddenFrom;

  /// The seller must act: the shop is about to leave the catalog, has left it, or is blocked.
  bool get alarming => state == SubscriptionState.grace || state == SubscriptionState.expired || state == SubscriptionState.blocked;
}

/// The platform's settings the owner edits (decisions of day 7 as defaults).
@immutable
class PlatformSettings {
  const PlatformSettings({
    required this.graceDays,
    required this.reminderDays,
    required this.trialDays,
    required this.founderPrice,
    required this.founderMonths,
    required this.founderSlots,
  });

  factory PlatformSettings.fromJson(Map<String, dynamic> j) => PlatformSettings(
    graceDays: _int(j['graceDays']),
    reminderDays: _int(j['reminderDays']),
    trialDays: _int(j['trialDays']),
    founderPrice: _money(j['founderPrice']),
    founderMonths: _int(j['founderMonths']),
    founderSlots: _int(j['founderSlots']),
  );

  final int graceDays;
  final int reminderDays;
  final int trialDays;
  final double founderPrice;
  final int founderMonths;
  final int founderSlots;
}

enum PaymentMethod { cash, transfer }

@immutable
class PaymentInfo {
  const PaymentInfo({
    required this.id,
    required this.planId,
    required this.months,
    required this.amount,
    required this.method,
    required this.note,
    required this.paidFrom,
    required this.paidUntil,
    required this.cancelled,
    required this.createdAt,
  });

  factory PaymentInfo.fromJson(Map<String, dynamic> j) => PaymentInfo(
    id: j['id'] as String,
    planId: j['planId'] as String,
    months: _int(j['months']),
    amount: _money(j['amount']),
    method: j['method'] == 'transfer' ? PaymentMethod.transfer : PaymentMethod.cash,
    note: j['note'] as String? ?? '',
    paidFrom: _date(j['paidFrom'])!,
    paidUntil: _date(j['paidUntil'])!,
    cancelled: j['cancelled'] as bool? ?? false,
    createdAt: _date(j['createdAt'])!,
  );

  final String id;
  final String planId;
  final int months;
  final double amount;
  final PaymentMethod method;
  final String note;
  final DateTime paidFrom;
  final DateTime paidUntil;
  final bool cancelled;
  final DateTime createdAt;
}

/// A shop as the owner sees it: who runs it, the plan, where it stands with paying.
@immutable
class AdminShop {
  const AdminShop({
    required this.id,
    required this.name,
    this.logoUrl,
    this.ownerId,
    this.ownerName,
    this.ownerPhone,
    required this.status,
    required this.plan,
    required this.founder,
    required this.subscription,
    required this.productCount,
    required this.createdAt,
    this.payments = const [],
    this.verified = false,
  });

  factory AdminShop.fromJson(Map<String, dynamic> j) {
    final owner = j['owner'] as Map<String, dynamic>?;
    return AdminShop(
      id: j['id'] as String,
      name: j['name'] as String,
      logoUrl: j['logoUrl'] as String?,
      ownerId: owner?['id'] as String?,
      ownerName: owner?['name'] as String?,
      ownerPhone: owner?['phone'] as String?,
      status: j['status'] as String,
      plan: PlanInfo.fromJson(j['plan'] as Map<String, dynamic>),
      founder: j['founder'] as bool? ?? false,
      subscription: SubscriptionInfo.fromJson(j['subscription'] as Map<String, dynamic>),
      productCount: _int(j['productCount']),
      createdAt: _date(j['createdAt'])!,
      payments: [for (final p in j['payments'] as List? ?? const []) PaymentInfo.fromJson(p as Map<String, dynamic>)],
      verified: j['verified'] as bool? ?? false,
    );
  }

  final String id;
  final String name;
  final String? logoUrl;
  final String? ownerId;
  final String? ownerName;
  final String? ownerPhone;

  /// active, blocked or pending (the trader has not entered the invite code yet).
  final String status;
  final PlanInfo plan;
  final bool founder;
  final SubscriptionInfo subscription;
  final int productCount;
  final DateTime createdAt;

  /// The newest first (only in the shop's own page).
  final List<PaymentInfo> payments;

  /// "Verified trader" badge (day 8), set by the owner.
  final bool verified;

  bool get blocked => status == 'blocked';
}

/// Shop filters of the owner's list.
enum ShopFilter { all, paid, ending, grace, expired, blocked, pending }

// ---- figures -------------------------------------------------------------------------------------

/// The owner's overview (spec, section 4): users, shops, orders and subscription income.
@immutable
class OwnerStats {
  const OwnerStats(this.json);

  final Map<String, dynamic> json;

  int _of(String group, String key) => _int((json[group] as Map<String, dynamic>)[key]);
  double _sum(String group, String key) => _money((json[group] as Map<String, dynamic>)[key]);

  int get users => _of('users', 'total');
  int get buyers => _of('users', 'buyers');
  int get sellers => _of('users', 'sellers');
  int get newUsersToday => _of('users', 'newToday');
  int get newUsersWeek => _of('users', 'newWeek');

  int get shops => _of('shops', 'total');
  int get shopsPaid => _of('shops', 'paid');
  int get shopsEnding => _of('shops', 'ending');
  int get shopsGrace => _of('shops', 'grace');
  int get shopsExpired => _of('shops', 'expired');
  int get shopsBlocked => _of('shops', 'blocked');
  int get shopsPending => _of('shops', 'pending');
  int get founders => _of('shops', 'founders');

  int get productsVisible => _of('products', 'visible');
  int get productsHidden => _of('products', 'hiddenByOwner');

  int get ordersToday => _of('orders', 'today');
  int get ordersWeek => _of('orders', 'week');
  int get ordersMonth => _of('orders', 'month');
  double get deliveredMonthAmount => _sum('orders', 'deliveredMonthAmount');

  double get revenueThisMonth => _sum('revenue', 'thisMonth');
  double get revenueLastMonth => _sum('revenue', 'lastMonth');
  double get revenueTotal => _sum('revenue', 'total');

  int get openReports => _of('reports', 'open');

  List<DayFigure> get ordersByDay => [
    for (final d in json['ordersByDay'] as List)
      DayFigure(DateTime.parse((d as Map<String, dynamic>)['day'] as String), _int(d['orders']), _money(d['amount'])),
  ];

  List<MonthFigure> get revenueByMonth => [
    for (final m in json['revenueByMonth'] as List)
      MonthFigure(DateTime.parse('${(m as Map<String, dynamic>)['month']}-01'), _money(m['amount']), _int(m['payments'])),
  ];
}

// ---- complaints --------------------------------------------------------------------------------

enum ReportAction { dismiss, hideProduct, hideReview, blockShop, blockUser }

const _actionNames = {
  ReportAction.dismiss: 'dismiss',
  ReportAction.hideProduct: 'hide_product',
  ReportAction.hideReview: 'hide_review',
  ReportAction.blockShop: 'block_shop',
  ReportAction.blockUser: 'block_user',
};

/// What a complaint is about: a product, a shop, a chat message or a whole conversation.
@immutable
class ReportInfo {
  const ReportInfo(this.json);

  final Map<String, dynamic> json;

  Map<String, dynamic> get _target => json['target'] as Map<String, dynamic>;
  Map<String, dynamic>? _part(String key) => _target[key] as Map<String, dynamic>?;

  String get id => json['id'] as String;
  String get targetType => json['targetType'] as String;
  String get reason => json['reason'] as String;
  String get note => json['note'] as String? ?? '';
  String get status => json['status'] as String;
  String? get resolution => json['resolution'] as String?;
  String get ownerNote => json['ownerNote'] as String? ?? '';
  String? get reporterName => (json['reporter'] as Map<String, dynamic>?)?['name'] as String?;
  int get sameTarget => _int(json['sameTarget']);
  DateTime get createdAt => _date(json['createdAt'])!;
  DateTime? get resolvedAt => _date(json['resolvedAt']);
  bool get open => status == 'open';

  bool get exists => _target['exists'] as bool? ?? false;
  String? get shopId => _part('shop')?['id'] as String?;
  String? get shopName => _part('shop')?['name'] as String?;
  bool get shopBlocked => _part('shop')?['status'] == 'blocked';
  String? get productTitle => _part('product')?['title'] as String?;
  String? get productPhotoUrl => _part('product')?['photoUrl'] as String?;
  bool get productHidden => _part('product')?['hidden'] as bool? ?? false;
  String? get userName => _part('user')?['name'] as String?;
  String? get userRole => _part('user')?['role'] as String?;
  bool get userBlocked => _part('user')?['isBlocked'] as bool? ?? false;
  String? get buyerName => _part('buyer')?['name'] as String?;
  int? get reviewRating => (_part('review')?['rating'] as num?)?.toInt();
  String? get reviewText => _part('review')?['text'] as String?;
  bool get reviewHidden => _part('review')?['hidden'] as bool? ?? false;

  List<ReportAction> get actions => [
    for (final a in json['actions'] as List? ?? const []) ..._actionNames.entries.where((e) => e.value == a).map((e) => e.key),
  ];
}

/// A message of the short piece of a reported chat (the owner sees only that piece).
@immutable
class ExcerptMessage {
  const ExcerptMessage({
    required this.seq,
    required this.fromShop,
    required this.kind,
    required this.text,
    this.media,
    required this.createdAt,
  });

  factory ExcerptMessage.fromJson(Map<String, dynamic> j) => ExcerptMessage(
    seq: _int(j['seq']),
    fromShop: j['side'] == 'shop',
    kind: chatKindFromApi(j['kind'] as String),
    text: j['text'] as String? ?? '',
    media: j['media'] == null ? null : ChatMedia.fromJson(j['media'] as Map<String, dynamic>),
    createdAt: _date(j['createdAt'])!,
  );

  final int seq;
  final bool fromShop;
  final ChatKind kind;
  final String text;
  final ChatMedia? media;
  final DateTime createdAt;
}

@immutable
class ReportDetail {
  const ReportDetail({required this.report, this.focusSeq, this.messages});

  factory ReportDetail.fromJson(Map<String, dynamic> j) {
    final chat = j['chat'] as Map<String, dynamic>?;
    return ReportDetail(
      report: ReportInfo(j),
      focusSeq: (chat?['focusSeq'] as num?)?.toInt(),
      messages: chat == null ? null : [for (final m in chat['messages'] as List) ExcerptMessage.fromJson(m as Map<String, dynamic>)],
    );
  }

  final ReportInfo report;

  /// The reported message (null for a complaint about the whole conversation).
  final int? focusSeq;

  /// Only for chat complaints: the reported message and up to 20 around it.
  final List<ExcerptMessage>? messages;
}

@immutable
class HiddenProduct {
  const HiddenProduct({
    required this.id,
    required this.title,
    this.photoUrl,
    required this.shopName,
    required this.reason,
    required this.hiddenAt,
  });

  factory HiddenProduct.fromJson(Map<String, dynamic> j) => HiddenProduct(
    id: j['id'] as String,
    title: j['title'] as String,
    photoUrl: j['photoUrl'] as String?,
    shopName: (j['shop'] as Map<String, dynamic>)['name'] as String,
    reason: j['reason'] as String? ?? '',
    hiddenAt: _date(j['hiddenAt'])!,
  );

  final String id;
  final String title;
  final String? photoUrl;
  final String shopName;
  final String reason;
  final DateTime hiddenAt;
}

// ---- categories and banners ------------------------------------------------------------------------

@immutable
class AdminCategory {
  const AdminCategory({
    required this.id,
    required this.nameRu,
    required this.nameTk,
    required this.icon,
    required this.sort,
    required this.isActive,
    required this.productCount,
  });

  factory AdminCategory.fromJson(Map<String, dynamic> j) => AdminCategory(
    id: j['id'] as String,
    nameRu: j['nameRu'] as String,
    nameTk: j['nameTk'] as String,
    icon: j['icon'] as String,
    sort: _int(j['sort']),
    isActive: j['isActive'] as bool? ?? true,
    productCount: _int(j['productCount']),
  );

  final String id;
  final String nameRu;
  final String nameTk;
  final String icon;
  final int sort;
  final bool isActive;
  final int productCount;

  String name(Locale locale) => locale.languageCode == 'tk' ? nameTk : nameRu;
}

enum BannerLink { none, shop, category }

@immutable
class AdminBanner {
  const AdminBanner({
    required this.id,
    required this.imageUrl,
    required this.thumbUrl,
    required this.linkType,
    this.linkId,
    required this.title,
    required this.sort,
    required this.isActive,
    required this.linkWorks,
    this.shopName,
  });

  factory AdminBanner.fromJson(Map<String, dynamic> j) => AdminBanner(
    id: j['id'] as String,
    imageUrl: j['imageUrl'] as String,
    thumbUrl: j['thumbUrl'] as String,
    linkType: BannerLink.values.firstWhere((t) => t.name == j['linkType'], orElse: () => BannerLink.none),
    linkId: j['linkId'] as String?,
    title: j['title'] as String? ?? '',
    sort: _int(j['sort']),
    isActive: j['isActive'] as bool? ?? true,
    linkWorks: j['linkWorks'] as bool? ?? true,
    shopName: j['shopName'] as String?,
  );

  final String id;
  final String imageUrl;
  final String thumbUrl;
  final BannerLink linkType;
  final String? linkId;
  final String title;
  final int sort;
  final bool isActive;

  /// False when the shop or category it leads to is hidden now: buyers don't see the banner.
  final bool linkWorks;

  /// The shop it leads to, by name.
  final String? shopName;
}

/// A message the owner sent to all sellers or all buyers.
@immutable
class BroadcastInfo {
  const BroadcastInfo({
    required this.id,
    required this.audience,
    required this.title,
    required this.body,
    required this.createdAt,
    required this.recipients,
    required this.pushed,
  });

  factory BroadcastInfo.fromJson(Map<String, dynamic> j) => BroadcastInfo(
    id: j['id'] as String,
    audience: j['audience'] as String,
    title: j['title'] as String,
    body: j['body'] as String,
    createdAt: DateTime.parse(j['createdAt'] as String).toLocal(),
    recipients: (j['recipients'] as num).toInt(),
    pushed: (j['pushed'] as num).toInt(),
  );

  final String id;

  /// "sellers" or "buyers".
  final String audience;
  final String title;
  final String body;
  final DateTime createdAt;
  final int recipients;
  final int pushed;
}

@immutable
class AdminUser {
  const AdminUser({required this.id, required this.role, required this.name, this.phone, required this.isBlocked, required this.createdAt});

  factory AdminUser.fromJson(Map<String, dynamic> j) => AdminUser(
    id: j['id'] as String,
    role: j['role'] as String,
    name: j['name'] as String,
    phone: j['phone'] as String?,
    isBlocked: j['isBlocked'] as bool? ?? false,
    createdAt: _date(j['createdAt'])!,
  );

  final String id;
  final String role;
  final String name;
  final String? phone;
  final bool isBlocked;
  final DateTime createdAt;
}

/// The owner panel's server calls. Every one of them is checked on the server: only an owner
/// account gets an answer, and every change is written to the audit log there.
class OwnerApi {
  const OwnerApi(this.api);

  final ApiClient api;

  Future<OwnerStats> stats() async => OwnerStats(await api.get('/admin/stats'));

  // Shops and payments.

  Future<({List<AdminShop> items, int total, int founders})> shops({
    ShopFilter filter = ShopFilter.all,
    String search = '',
    int offset = 0,
  }) async {
    final query = <String, String>{
      if (filter != ShopFilter.all) 'state': filter.name,
      if (search.trim().isNotEmpty) 'search': search.trim(),
      'limit': '30',
      'offset': '$offset',
    };
    final res = await api.get('/admin/shops?${Uri(queryParameters: query).query}');
    return (
      items: [for (final s in res['items'] as List) AdminShop.fromJson(s as Map<String, dynamic>)],
      total: _int(res['total']),
      founders: _int(res['founders']),
    );
  }

  Future<AdminShop> shop(String id) async => AdminShop.fromJson(await api.get('/admin/shops/$id'));

  Future<AdminShop> pay(
    String shopId, {
    required String planId,
    required int months,
    required double amount,
    required PaymentMethod method,
    String note = '',
  }) async => AdminShop.fromJson(
    await api.post('/admin/shops/$shopId/payments', {
      'planId': planId,
      'months': months,
      'amount': amount,
      'method': method.name,
      if (note.trim().isNotEmpty) 'note': note.trim(),
    }),
  );

  Future<AdminShop> cancelPayment(String shopId, String paymentId) async =>
      AdminShop.fromJson(await api.delete('/admin/shops/$shopId/payments/$paymentId'));

  Future<AdminShop> updateShop(String shopId, {bool? blocked, String? planId, bool? founder, bool? verified}) async => AdminShop.fromJson(
    await api.patch('/admin/shops/$shopId', {
      if (blocked != null) 'status': blocked ? 'blocked' : 'active',
      'planId': ?planId,
      'founder': ?founder,
      'verified': ?verified,
    }),
  );

  // Messages to all sellers or all buyers (day 8).

  Future<({List<BroadcastInfo> items, Map<String, ({int accounts, DateTime? nextAt})> audiences})> broadcasts() async {
    final res = await api.get('/admin/broadcasts');
    final audiences = res['audiences'] as Map<String, dynamic>;
    return (
      items: [for (final b in res['items'] as List) BroadcastInfo.fromJson(b as Map<String, dynamic>)],
      audiences: {
        for (final e in audiences.entries)
          e.key: (
            accounts: ((e.value as Map<String, dynamic>)['accounts'] as num).toInt(),
            nextAt: (e.value as Map<String, dynamic>)['nextAt'] == null ? null : DateTime.parse(e.value['nextAt'] as String).toLocal(),
          ),
      },
    );
  }

  Future<BroadcastInfo> sendBroadcast({required String audience, required String title, required String body}) async =>
      BroadcastInfo.fromJson(await api.post('/admin/broadcasts', {'audience': audience, 'title': title.trim(), 'body': body.trim()}));

  // Tariffs and settings.

  Future<List<PlanInfo>> plans() async => [
    for (final p in (await api.get('/admin/plans'))['items'] as List) PlanInfo.fromJson(p as Map<String, dynamic>),
  ];

  Future<PlanInfo> updatePlan(String id, Map<String, Object?> changes) async =>
      PlanInfo.fromJson(await api.patch('/admin/plans/$id', changes));

  Future<PlatformSettings> settings() async => PlatformSettings.fromJson(await api.get('/admin/settings'));

  Future<PlatformSettings> updateSettings(Map<String, Object> changes) async =>
      PlatformSettings.fromJson(await api.patch('/admin/settings', changes));

  // Complaints.

  Future<({List<ReportInfo> items, int total, int open})> reports({bool closed = false, int offset = 0}) async {
    final res = await api.get('/admin/reports?status=${closed ? 'closed' : 'open'}&limit=30&offset=$offset');
    return (
      items: [for (final r in res['items'] as List) ReportInfo(r as Map<String, dynamic>)],
      total: _int(res['total']),
      open: _int(res['open']),
    );
  }

  /// Opening a chat complaint is written to the audit log on the server.
  Future<ReportDetail> report(String id) async => ReportDetail.fromJson(await api.get('/admin/reports/$id'));

  Future<ReportInfo> resolve(String id, ReportAction action, {String note = ''}) async => ReportInfo(
    await api.post('/admin/reports/$id/resolve', {'action': _actionNames[action], if (note.trim().isNotEmpty) 'note': note.trim()}),
  );

  Future<List<HiddenProduct>> hiddenProducts() async => [
    for (final p in (await api.get('/admin/products/hidden'))['items'] as List) HiddenProduct.fromJson(p as Map<String, dynamic>),
  ];

  Future<void> unhideProduct(String id) => api.post('/admin/products/$id/unhide');

  // Categories and banners.

  Future<({List<AdminCategory> items, List<String> icons})> categories() async {
    final res = await api.get('/admin/categories');
    return (
      items: [for (final c in res['items'] as List) AdminCategory.fromJson(c as Map<String, dynamic>)],
      icons: (res['icons'] as List).cast<String>(),
    );
  }

  Future<AdminCategory> createCategory({required String nameRu, required String nameTk, required String icon}) async =>
      AdminCategory.fromJson(await api.post('/admin/categories', {'nameRu': nameRu, 'nameTk': nameTk, 'icon': icon}));

  Future<AdminCategory> updateCategory(String id, Map<String, Object> changes) async =>
      AdminCategory.fromJson(await api.patch('/admin/categories/$id', changes));

  Future<void> deleteCategory(String id) => api.delete('/admin/categories/$id');

  Future<List<AdminBanner>> banners() async => [
    for (final b in (await api.get('/admin/banners'))['items'] as List) AdminBanner.fromJson(b as Map<String, dynamic>),
  ];

  Future<AdminBanner> createBanner({
    required List<int> bytes,
    required String filename,
    required String contentType,
    required BannerLink linkType,
    String? linkId,
    String title = '',
    void Function(double sent)? onProgress,
  }) async => AdminBanner.fromJson(
    await api.uploadParts(
      '/admin/banners',
      fields: {'linkType': linkType.name, 'linkId': ?linkId, if (title.trim().isNotEmpty) 'title': title.trim()},
      files: [(field: 'file', bytes: bytes, filename: filename, contentType: contentType)],
      onProgress: onProgress,
    ),
  );

  Future<AdminBanner> updateBanner(String id, Map<String, Object?> changes) async =>
      AdminBanner.fromJson(await api.patch('/admin/banners/$id', changes));

  Future<void> deleteBanner(String id) => api.delete('/admin/banners/$id');

  // Users.

  Future<({List<AdminUser> items, int total})> users({String search = '', String? role, int offset = 0}) async {
    final query = <String, String>{
      if (search.trim().isNotEmpty) 'search': search.trim(),
      'role': ?role,
      'limit': '30',
      'offset': '$offset',
    };
    final res = await api.get('/admin/users?${Uri(queryParameters: query).query}');
    return (items: [for (final u in res['items'] as List) AdminUser.fromJson(u as Map<String, dynamic>)], total: _int(res['total']));
  }

  Future<void> blockUser(String id, bool blocked) => api.post('/admin/users/$id/${blocked ? 'block' : 'unblock'}');

  /// A temporary password to tell the person; the app then asks them for a new one.
  Future<String> resetPassword(String id) async => (await api.post('/admin/users/$id/reset-password'))['temporaryPassword'] as String;

  /// Addresses this person used (for a police request). Only the owner may read it; the server audits the look.
  Future<List<IpEvent>> userIps(String id) async => [
    for (final e in (await api.get('/admin/users/$id/ips'))['items'] as List) IpEvent.fromJson(e as Map<String, dynamic>),
  ];
}

/// One line of the IP log: how (register/login/order), from where (address and port), on which app, when.
@immutable
class IpEvent {
  const IpEvent({required this.kind, required this.ip, this.port, required this.device, required this.note, required this.at});

  factory IpEvent.fromJson(Map<String, dynamic> j) => IpEvent(
    kind: j['kind'] as String,
    ip: j['ip'] as String,
    port: (j['port'] as num?)?.toInt(),
    device: j['device'] as String? ?? '',
    note: j['note'] as String? ?? '',
    at: DateTime.parse(j['at'] as String).toLocal(),
  );

  final String kind;
  final String ip;
  final int? port;
  final String device;
  final String note;
  final DateTime at;

  /// "203.0.113.7:54321" — the address and port the police need together with the time.
  String get address => port == null ? ip : '$ip:$port';
}
