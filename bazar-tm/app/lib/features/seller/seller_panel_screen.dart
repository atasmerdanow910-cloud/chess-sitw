import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../core/format/money.dart';
import '../../core/theme/tokens.dart';
import '../../data/catalog.dart' show Paged;
import '../../data/reviews_remote.dart';
import '../../data/mock_data.dart';
import '../../data/models.dart';
import '../../data/orders_remote.dart';
import '../../data/seller_remote.dart';
import '../../data/stores.dart';
import '../../l10n/app_localizations.dart';
import '../../ui/api_errors.dart';
import '../../ui/common.dart';
import '../../ui/charts.dart';
import '../../ui/photos.dart';
import '../orders/orders_screen.dart';
import '../orders/remote_orders.dart';
import 'product_edit_screen.dart';
import 'remote_product_edit_screen.dart';
import 'shop_link_screen.dart';
import '../reviews/reviews_ui.dart';

/// The owner's reason for hiding a product: a complaint reason code, or their own words.
String moderationReasonText(AppLocalizations l, String reason) => switch (reason) {
  'fraud' => l.reasonFraud,
  'prohibited' => l.reasonProhibited,
  'wrong_info' => l.reasonWrongInfo,
  'spam' => l.reasonSpam,
  'rude' => l.reasonRude,
  'other' => l.reasonOther,
  _ => reason,
};

String planLabel(AppLocalizations l, SubscriptionPlan plan) => switch (plan) {
  SubscriptionPlan.trial => l.planTrial,
  SubscriptionPlan.start => l.planStart,
  SubscriptionPlan.business => l.planBusiness,
  SubscriptionPlan.pro => l.planPro,
};

/// Seller panel (inside the app): overview, products, orders, shop profile.
/// A seller signed in through the server works with real data; the demo build shows test data.
class SellerPanelScreen extends StatefulWidget {
  const SellerPanelScreen({super.key, this.initialTab = 0});

  /// 0 overview, 1 products, 2 orders, 3 reviews, 4 shop.
  final int initialTab;

  @override
  State<SellerPanelScreen> createState() => _SellerPanelScreenState();
}

class _SellerPanelScreenState extends State<SellerPanelScreen> {
  /// Reviews still waiting for the shop's answer (the badge on the "Отзывы" tab).
  final _unanswered = ValueNotifier(0);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !context.realSeller) return;
      final store = context.app.sellerRemote;
      if (!store.loaded && !store.loading) store.load();
      // The badge on the Reviews tab; without it the tab still works.
      context.reviewsApi.mine(unanswered: true).then<void>((page) {
        if (mounted) _unanswered.value = page.unanswered;
      }, onError: (Object _) {});
    });
  }

  @override
  void dispose() {
    _unanswered.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final real = context.realSeller;
    return real
        ? ListenableBuilder(listenable: context.app.sellerRemote, builder: (context, _) => _frame(context, true))
        : _frame(context, false);
  }

  Widget _frame(BuildContext context, bool real) {
    final l = context.l10n;
    final p = context.palette;
    final shop = MockData.shop(context.app.seller.shopId);
    final remote = real ? context.app.sellerRemote.shop : null;
    final realShop = context.app.auth.user?.shop;
    final name = remote?.name ?? realShop?.name ?? shop.name;
    return DefaultTabController(
      length: 5,
      initialIndex: widget.initialTab,
      child: PageScaffold(
        title: l.sellerPanel,
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpace.lg, 0, AppSpace.lg, AppSpace.sm),
              child: Row(
                children: [
                  if (remote?.logoUrl != null)
                    SizedBox(width: 36, height: 36, child: NetPhoto(remote!.logoUrl!, radius: 12))
                  else
                    ShopAvatar(name == shop.name ? shop : _realShopLook(shop, name), size: 36),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(name, style: context.text.titleMedium, overflow: TextOverflow.ellipsis),
                  ),
                ],
              ),
            ),
            if (remote?.subscription != null) _SubscriptionAlert(subscription: remote!.subscription!),
            TabBar(
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.md),
              dividerColor: Colors.transparent,
              indicatorSize: TabBarIndicatorSize.tab,
              indicator: BoxDecoration(color: p.accentSoft, borderRadius: BorderRadius.circular(99)),
              labelColor: p.accent,
              unselectedLabelColor: p.textSecondary,
              labelStyle: context.text.labelMedium,
              splashBorderRadius: BorderRadius.circular(99),
              tabs: [
                Tab(height: 38, text: l.sellerOverview),
                Tab(height: 38, text: l.sellerProducts),
                Tab(
                  height: 38,
                  child: real
                      ? ListenableBuilder(
                          listenable: context.app.sellerOrders,
                          builder: (context, _) {
                            final waiting = context.app.sellerOrders.waiting;
                            // The count sits beside the word, not over it.
                            return Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(l.sellerOrders),
                                if (waiting > 0) ...[const SizedBox(width: 6), Badge(label: Text('$waiting'))],
                              ],
                            );
                          },
                        )
                      : Text(l.sellerOrders),
                ),
                Tab(
                  height: 38,
                  child: real
                      ? ValueListenableBuilder<int>(
                          valueListenable: _unanswered,
                          builder: (context, waiting, _) => Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(l.reviewsTitle),
                              if (waiting > 0) ...[const SizedBox(width: 6), Badge(label: Text('$waiting'))],
                            ],
                          ),
                        )
                      : Text(l.reviewsTitle),
                ),
                Tab(height: 38, text: l.shopProfile),
              ],
            ),
            const SizedBox(height: AppSpace.sm),
            Expanded(
              child: TabBarView(
                children: real
                    ? [
                        const _RealOverview(),
                        const _RealProducts(),
                        const _RealOrders(),
                        _RealReviews(unanswered: _unanswered),
                        const _RealShopProfile(),
                      ]
                    : [
                        const _Overview(),
                        const _Products(),
                        const _Orders(),
                        EmptyState(icon: Icons.rate_review_outlined, title: l.reviewsEmpty),
                        const _ShopProfile(),
                      ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The seller's real shop drawn like the demo one (same colour), with its own initials.
Shop _realShopLook(Shop demo, String name) => Shop(
  id: demo.id,
  name: name,
  descriptionRu: '',
  descriptionTk: '',
  market: '',
  hours: '',
  rating: 0,
  reviews: 0,
  verified: false,
  color: demo.color,
);

EdgeInsets _listPadding(BuildContext context) =>
    EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, AppSpace.xxl + MediaQuery.paddingOf(context).bottom);

class _Overview extends StatelessWidget {
  const _Overview();

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final app = context.app;
    return ListenableBuilder(
      listenable: Listenable.merge([app.products, app.orders]),
      builder: (context, _) {
        final seller = app.seller;
        final products = seller.products;
        final orders = app.orders.incoming;
        final views = products.fold(0, (sum, x) => sum + x.views);
        final revenue = orders.where((o) => o.status != OrderStatus.cancelled).fold<num>(0, (sum, o) => sum + o.total);
        final popular = [...products]..sort((a, b) => b.views.compareTo(a.views));
        return ListView(
          padding: _listPadding(context),
          children: [
            InfoNote(l.demoData, icon: Icons.science_outlined),
            const SizedBox(height: AppSpace.md),
            _SubscriptionCard(seller: seller),
            const SizedBox(height: AppSpace.xl),
            Row(
              children: [
                Expanded(child: Text(l.statistics, style: context.text.titleLarge)),
                Text(l.last30Days, style: context.text.bodySmall?.copyWith(color: p.textTertiary)),
              ],
            ),
            const SizedBox(height: AppSpace.md),
            LayoutBuilder(
              builder: (context, c) {
                final columns = c.maxWidth >= 560 ? 4 : 2;
                final width = (c.maxWidth - (columns - 1) * AppSpace.md) / columns;
                return Wrap(
                  spacing: AppSpace.md,
                  runSpacing: AppSpace.md,
                  children: [
                    for (final (label, value) in [
                      (l.statViews, formatNumber(views)),
                      (l.statOrders, formatNumber(orders.length)),
                      (l.statRevenue, formatNumber(revenue.round())),
                      (l.statProducts, formatNumber(products.length)),
                    ])
                      SizedBox(
                        width: width,
                        child: _StatTile(label: label, value: value),
                      ),
                  ],
                );
              },
            ),
            const SizedBox(height: AppSpace.xl),
            Text(l.popularProducts, style: context.text.titleLarge),
            Text('${l.statViews} · ${l.last30Days}', style: context.text.bodySmall?.copyWith(color: p.textTertiary)),
            const SizedBox(height: AppSpace.md),
            SurfaceCard(
              padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.lg, AppSpace.md),
              child: popular.isEmpty
                  ? Text(l.productsEmpty, style: context.text.bodyMedium?.copyWith(color: p.textSecondary))
                  : _RankedBars(items: [for (final x in popular.take(5)) (x.title, x.views)]),
            ),
          ],
        );
      },
    );
  }
}

/// Subscription status with a meter of days left in the paid month.
/// The fill turns to the warning color 5 days before the end (spec, section 4).
class _SubscriptionCard extends StatelessWidget {
  const _SubscriptionCard({required this.seller});

  final SellerStore seller;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    // A real seller: the server's plan and paying state. The demo build: its test data.
    final remote = context.realSeller ? context.app.sellerRemote.shop : null;
    final sub = remote?.subscription;
    final paidUntil = sub?.paidUntil ?? seller.paidUntil;
    final planName = remote?.plan?.name(context.locale) ?? planLabel(l, seller.plan);
    final daysLeft = sub?.daysLeft ?? (paidUntil.difference(DateTime.now()).inHours / 24).ceil().clamp(0, 9999);
    final state = sub?.state ?? (daysLeft <= 5 ? SubscriptionState.ending : SubscriptionState.paid);
    final alarm = state == SubscriptionState.grace || state == SubscriptionState.expired || state == SubscriptionState.blocked;
    final soon = state == SubscriptionState.ending;
    final fill = alarm ? p.danger : (soon ? p.warn : p.chart1);
    final paid = state == SubscriptionState.paid || state == SubscriptionState.ending;
    final ratio = paid ? (daysLeft / 30).clamp(0.0, 1.0) : 0.0;
    return SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.workspace_premium_outlined, color: p.textSecondary, size: 20),
              const SizedBox(width: 8),
              Expanded(child: Text(l.subscription, style: context.text.titleMedium)),
              Text(l.planName(planName), style: context.text.labelMedium?.copyWith(color: p.textSecondary)),
            ],
          ),
          const SizedBox(height: AppSpace.md),
          Text(l.paidUntil(formatDate(paidUntil)), style: context.text.titleLarge),
          const SizedBox(height: AppSpace.md),
          Semantics(
            label: paid ? l.daysLeft(daysLeft) : _alertTitle(l, state),
            // Meter: the track is a light step of the fill's own hue, so the bar reads end to end.
            child: Container(
              height: 8,
              width: double.infinity,
              alignment: Alignment.centerLeft,
              decoration: BoxDecoration(color: fill.withValues(alpha: 0.24), borderRadius: BorderRadius.circular(4)),
              child: FractionallySizedBox(
                widthFactor: ratio,
                heightFactor: 1,
                child: DecoratedBox(
                  decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(4)),
                ),
              ),
            ),
          ),
          const SizedBox(height: AppSpace.sm),
          Row(
            children: [
              if (soon || alarm) ...[Icon(Icons.warning_amber_rounded, size: 18, color: fill), const SizedBox(width: 6)],
              Expanded(
                child: Text(
                  paid ? l.daysLeft(daysLeft) : _alertTitle(l, state),
                  style: context.text.bodyMedium?.copyWith(color: p.textSecondary),
                ),
              ),
            ],
          ),
          if (soon) ...[const SizedBox(height: AppSpace.md), Text(l.subscriptionSoon, style: context.text.bodyMedium)],
          if (remote != null) ...[
            const SizedBox(height: AppSpace.md),
            Text(l.howToPay, style: context.text.bodySmall?.copyWith(color: p.textSecondary)),
            const SizedBox(height: AppSpace.sm),
            OutlinedButton.icon(
              onPressed: () => showModalBottomSheet<void>(context: context, useSafeArea: true, builder: (_) => const _PlansSheet()),
              icon: const Icon(Icons.sell_outlined, size: 20),
              label: Text(l.plansAndPrices),
            ),
          ],
        ],
      ),
    );
  }
}

String _alertTitle(AppLocalizations l, SubscriptionState state) => switch (state) {
  SubscriptionState.grace => l.subGraceTitle,
  SubscriptionState.expired => l.subExpiredTitle,
  SubscriptionState.blocked => l.subBlockedTitle,
  _ => l.subscriptionSoon,
};

/// On top of every tab of the seller panel while paying needs attention: amber in the last days,
/// red in the grace days (owner's decision of day 7), when the shop is hidden or blocked.
class _SubscriptionAlert extends StatelessWidget {
  const _SubscriptionAlert({required this.subscription});

  final SubscriptionInfo subscription;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final s = subscription;
    final (color, icon, title, text) = switch (s.state) {
      SubscriptionState.ending => (p.warn, Icons.schedule_rounded, l.daysLeft(s.daysLeft ?? 0), l.subscriptionSoon),
      SubscriptionState.grace => (p.danger, Icons.warning_amber_rounded, l.subGraceTitle, l.subGraceText(s.daysLeft ?? 0)),
      SubscriptionState.expired => (p.danger, Icons.visibility_off_rounded, l.subExpiredTitle, l.subExpiredText),
      SubscriptionState.blocked => (p.danger, Icons.block_rounded, l.subBlockedTitle, l.subBlockedText),
      _ => (null, null, null, null),
    };
    if (color == null) return const SizedBox.shrink();
    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.fromLTRB(AppSpace.lg, 0, AppSpace.lg, AppSpace.sm),
        padding: const EdgeInsets.all(AppSpace.md),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(AppRadii.md),
          border: Border.all(color: color.withValues(alpha: 0.6)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color),
            const SizedBox(width: AppSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title!, style: context.text.titleSmall),
                  const SizedBox(height: 2),
                  Text(text!, style: context.text.bodySmall?.copyWith(color: p.text)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Tariffs and prices from the server, with how paying works (in person, cash or transfer).
class _PlansSheet extends StatelessWidget {
  const _PlansSheet();

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final current = context.app.sellerRemote.shop?.plan?.id;
    return FutureBuilder<List<PlanInfo>>(
      future: context.app.sellerRemote.plans(),
      builder: (context, snap) {
        final plans = snap.data;
        return ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.xl),
          children: [
            Text(l.plansAndPrices, style: context.text.titleLarge),
            const SizedBox(height: AppSpace.md),
            if (snap.hasError) Text(errorText(l, snap.error!)),
            if (plans == null && !snap.hasError) const Center(child: CircularProgressIndicator()),
            for (final plan in plans ?? const <PlanInfo>[])
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  plan.id == current ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded,
                  color: plan.id == current ? p.accent : p.textTertiary,
                ),
                title: Text(plan.name(context.locale)),
                subtitle: Text(
                  [
                    plan.productLimit == null ? l.planUnlimited : l.productsCount(plan.productLimit!),
                    if (plan.priority) l.planPriority,
                  ].join(' · '),
                ),
                trailing: Text(l.perMonth(formatTmt(plan.price)), style: context.text.labelLarge),
              ),
            const SizedBox(height: AppSpace.md),
            InfoNote(l.howToPay, icon: Icons.payments_outlined),
          ],
        );
      },
    );
  }
}

/// Stat tile: label, then the value in semibold with proportional figures.
class _StatTile extends StatelessWidget {
  const _StatTile({required this.label, required this.value, this.icon});

  final String label;
  final String value;

  /// Drawn before the value (a star for the rating: fonts may lack the "★" sign).
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      label: '$label: $value',
      excludeSemantics: true,
      child: SurfaceCard(
        padding: const EdgeInsets.all(AppSpace.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.bodySmall?.copyWith(color: p.textSecondary),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                if (icon != null) ...[Icon(icon, size: 22, color: p.warn), const SizedBox(width: 4)],
                Flexible(
                  child: Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.headlineSmall?.copyWith(fontWeight: FontWeight.w600, letterSpacing: -0.3),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Ranked horizontal bars, one hue, largest first. Each row is name · bar · figure, so every
/// value is printed — no tooltip needed and the list doubles as the table view.
class _RankedBars extends StatelessWidget {
  const _RankedBars({required this.items});

  final List<(String, int)> items;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final max = items.fold(1, (m, e) => e.$2 > m ? e.$2 : m);
    return Column(
      children: [
        for (final (name, value) in items)
          Semantics(
            label: '$name: ${formatNumber(value)}',
            excludeSemantics: true,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.bodyMedium),
                      ),
                      const SizedBox(width: AppSpace.md),
                      Text(
                        formatNumber(value),
                        style: context.text.labelMedium?.copyWith(
                          color: p.textSecondary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  // Bar: 10 px thick, square at the baseline, 4 px rounded data end.
                  FractionallySizedBox(
                    widthFactor: (value / max).clamp(0.02, 1.0),
                    child: Container(
                      height: 10,
                      decoration: BoxDecoration(
                        color: p.chart1,
                        borderRadius: const BorderRadius.horizontal(right: Radius.circular(4)),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _Products extends StatelessWidget {
  const _Products();

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final app = context.app;
    return ListenableBuilder(
      listenable: app.products,
      builder: (context, _) {
        final products = app.seller.products;
        return ListView(
          padding: _listPadding(context),
          children: [
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const ProductEditScreen())),
                icon: const Icon(Icons.add_rounded),
                label: Text(l.addProduct),
              ),
            ),
            const SizedBox(height: AppSpace.md),
            if (products.isEmpty) EmptyState(icon: Icons.inventory_2_outlined, title: l.productsEmpty),
            for (final x in products) ...[_SellerProductRow(product: x), const SizedBox(height: AppSpace.sm)],
          ],
        );
      },
    );
  }
}

enum _ProductAction { edit, toggle, delete }

class _SellerProductRow extends StatelessWidget {
  const _SellerProductRow({required this.product});

  final Product product;

  Future<void> _confirmDelete(BuildContext context) async {
    final l = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l.deleteProductQuestion),
        content: Text(l.deleteProductText),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l.cancel)),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: context.palette.danger),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(l.delete),
          ),
        ],
      ),
    );
    if (ok == true && context.mounted) context.app.products.delete(product);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final stockColor = product.stock == 0 ? p.danger : (product.stock <= 5 ? p.warn : p.textSecondary);
    final stockText = product.stock == 0
        ? l.outOfStock
        : (product.stock <= 5 ? '${l.inStock(product.stock)} · ${l.lowStock}' : l.inStock(product.stock));
    return Opacity(
      opacity: product.visible ? 1 : 0.6,
      child: SurfaceCard(
        padding: const EdgeInsets.fromLTRB(10, 10, 4, 10),
        child: Row(
          children: [
            SizedBox(width: 58, height: 58, child: ProductImage(product: product, radius: 14, iconSize: 24)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(product.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.titleSmall),
                  const SizedBox(height: 2),
                  Text(formatTmt(product.price), style: context.text.bodyMedium),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      if (product.stock <= 5) ...[
                        Icon(
                          product.stock == 0 ? Icons.remove_shopping_cart_outlined : Icons.warning_amber_rounded,
                          size: 14,
                          color: stockColor,
                        ),
                        const SizedBox(width: 4),
                      ],
                      Flexible(
                        child: Text(
                          stockText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.bodySmall?.copyWith(color: stockColor),
                        ),
                      ),
                      if (!product.visible) ...[
                        const SizedBox(width: 6),
                        Icon(Icons.visibility_off_outlined, size: 14, color: p.textTertiary),
                        const SizedBox(width: 3),
                        Text(l.hidden, style: context.text.bodySmall?.copyWith(color: p.textTertiary)),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            PopupMenuButton<_ProductAction>(
              tooltip: l.editProduct,
              onSelected: (a) {
                switch (a) {
                  case _ProductAction.edit:
                    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => ProductEditScreen(product: product)));
                  case _ProductAction.toggle:
                    context.app.products.toggleVisible(product);
                    if (product.visible) context.showMessage(l.hiddenHint);
                  case _ProductAction.delete:
                    _confirmDelete(context);
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(value: _ProductAction.edit, child: Text(l.editProduct)),
                PopupMenuItem(value: _ProductAction.toggle, child: Text(product.visible ? l.hide : l.show)),
                PopupMenuItem(
                  value: _ProductAction.delete,
                  child: Text(l.delete, style: TextStyle(color: p.danger)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Orders extends StatefulWidget {
  const _Orders();

  @override
  State<_Orders> createState() => _OrdersState();
}

class _OrdersState extends State<_Orders> {
  OrderStatus? _filter;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final orders = context.app.orders;
    final labels = {
      OrderStatus.created: l.statusNew,
      OrderStatus.confirmed: l.statusConfirmed,
      OrderStatus.shipping: l.statusShipping,
      OrderStatus.delivered: l.statusDelivered,
      OrderStatus.cancelled: l.statusCancelled,
    };
    return ListenableBuilder(
      listenable: orders,
      builder: (context, _) {
        final all = orders.incoming;
        final shown = _filter == null ? all : all.where((o) => o.status == _filter).toList();
        Widget chip(String label, OrderStatus? value, int count) => Padding(
          padding: const EdgeInsets.only(right: 8),
          child: ChoiceChip(
            label: Text('$label · $count'),
            selected: _filter == value,
            showCheckmark: false,
            labelStyle: _filter == value ? context.text.labelMedium?.copyWith(color: p.accent) : null,
            onSelected: (_) => setState(() => _filter = value),
          ),
        );
        return Column(
          children: [
            SizedBox(
              height: 48,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: 4),
                children: [
                  chip(l.seeAll, null, all.length),
                  for (final e in labels.entries) chip(e.value, e.key, all.where((o) => o.status == e.key).length),
                ],
              ),
            ),
            Expanded(
              child: shown.isEmpty
                  ? EmptyState(icon: Icons.receipt_long_outlined, title: l.ordersEmpty)
                  : ListView.separated(
                      padding: _listPadding(context),
                      itemCount: shown.length,
                      separatorBuilder: (_, _) => const SizedBox(height: AppSpace.md),
                      itemBuilder: (context, i) =>
                          OrderCard(order: shown[i], showCustomer: true, onTap: () => showOrderDetails(context, shown[i], forSeller: true)),
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _ShopProfile extends StatefulWidget {
  const _ShopProfile();

  @override
  State<_ShopProfile> createState() => _ShopProfileState();
}

class _ShopProfileState extends State<_ShopProfile> {
  final _form = GlobalKey<FormState>();
  late final Shop _shop = MockData.shop(context.app.seller.shopId);
  late final _name = TextEditingController(text: _shop.name);
  late final _description = TextEditingController(text: _shop.description(context.locale));
  late final _market = TextEditingController(text: _shop.market);
  late final _hours = TextEditingController(text: _shop.hours);
  final _phone = TextEditingController(text: '+993 ');
  final _legal = TextEditingController();
  final _returns = TextEditingController();

  @override
  void dispose() {
    for (final c in [_name, _description, _market, _hours, _phone, _legal, _returns]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    String? required(String? v) => (v == null || v.trim().isEmpty) ? l.requiredField : null;
    const gap = SizedBox(height: AppSpace.md);
    return Form(
      key: _form,
      child: ListView(
        padding: _listPadding(context),
        children: [
          SurfaceCard(
            padding: const EdgeInsets.all(AppSpace.md),
            child: Row(
              children: [
                ShopAvatar(_shop, size: 56),
                const SizedBox(width: AppSpace.md),
                Expanded(child: Text(l.logo, style: context.text.titleSmall)),
                OutlinedButton(onPressed: context.comingSoon, child: Text(l.addPhoto)),
              ],
            ),
          ),
          const SizedBox(height: AppSpace.lg),
          TextFormField(
            controller: _name,
            decoration: InputDecoration(labelText: l.shopName),
            validator: required,
            maxLength: 60,
          ),
          gap,
          TextFormField(
            controller: _description,
            decoration: InputDecoration(labelText: l.shopDescription),
            minLines: 2,
            maxLines: 5,
            maxLength: 600,
          ),
          gap,
          TextFormField(
            controller: _market,
            decoration: InputDecoration(labelText: l.marketAddress),
            validator: required,
          ),
          gap,
          TextFormField(
            controller: _hours,
            decoration: InputDecoration(labelText: l.workingHours),
          ),
          gap,
          TextFormField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: InputDecoration(labelText: l.phone),
          ),
          gap,
          TextFormField(
            controller: _legal,
            decoration: InputDecoration(labelText: l.legalName),
          ),
          gap,
          TextFormField(
            controller: _returns,
            decoration: InputDecoration(labelText: l.returnPolicy),
            minLines: 2,
            maxLines: 5,
            maxLength: 1000,
          ),
          const SizedBox(height: AppSpace.sm),
          Text(l.demoData, style: context.text.bodySmall?.copyWith(color: p.textTertiary)),
          const SizedBox(height: AppSpace.lg),
          FilledButton(
            onPressed: () {
              if (_form.currentState!.validate()) context.showMessage(l.saved);
            },
            child: Text(l.save),
          ),
        ],
      ),
    );
  }
}

// ── The same panel on the server (signed-in seller) ─────────────────────────────

/// Loading, error with "Retry", or the content. Each tab listens to the store itself:
/// the tabs are const widgets and would not rebuild with the panel.
Widget _remoteState(BuildContext context, SellerRemoteStore store, Widget Function() content) {
  return ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      final l = context.l10n;
      if (!store.loaded && store.error == null) return const Center(child: CircularProgressIndicator());
      if (!store.loaded) {
        return EmptyState(icon: Icons.cloud_off_rounded, title: errorText(l, store.error!), actionLabel: l.retry, onAction: store.load);
      }
      return content();
    },
  );
}

class _RealOverview extends StatelessWidget {
  const _RealOverview();

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final store = context.app.sellerRemote;
    return _remoteState(context, store, () {
      final products = store.products;
      final attention = products.where((x) => x.photos.isEmpty || x.stock == 0).take(5).toList();
      return RefreshIndicator(
        onRefresh: store.load,
        child: ListView(
          padding: _listPadding(context),
          children: [
            _SubscriptionCard(seller: context.app.seller),
            const SizedBox(height: AppSpace.xl),
            Text(l.statistics, style: context.text.titleLarge),
            const SizedBox(height: AppSpace.md),
            LayoutBuilder(
              builder: (context, c) {
                final columns = c.maxWidth >= 560 ? 4 : 2;
                final width = (c.maxWidth - (columns - 1) * AppSpace.md) / columns;
                return Wrap(
                  spacing: AppSpace.md,
                  runSpacing: AppSpace.md,
                  children: [
                    for (final (label, value) in [
                      (l.statProducts, products.length),
                      (l.statInStock, products.where((x) => x.stock > 0).length),
                      (l.statHidden, products.where((x) => !x.visible).length),
                      (l.statNoPhoto, products.where((x) => x.photos.isEmpty).length),
                    ])
                      SizedBox(
                        width: width,
                        child: _StatTile(label: label, value: formatNumber(value)),
                      ),
                  ],
                );
              },
            ),
            // Day 8: views, orders, money, rating and what sells.
            const _SellerFigures(),
            const SizedBox(height: AppSpace.xl),
            Text(l.needsAttention, style: context.text.titleLarge),
            const SizedBox(height: AppSpace.md),
            if (attention.isEmpty)
              InfoNote(products.isEmpty ? l.productsEmpty : l.allGood, icon: Icons.check_circle_outline_rounded)
            else
              for (final x in attention) ...[_RealProductRow(product: x), const SizedBox(height: AppSpace.sm)],
            const SizedBox(height: AppSpace.lg),
            // Orders waiting for an answer: one tap to the orders tab.
            ListenableBuilder(
              listenable: context.app.sellerOrders,
              builder: (context, _) {
                final waiting = context.app.sellerOrders.waiting;
                if (waiting == 0) return const SizedBox.shrink();
                return Pressable(
                  semanticLabel: l.waitingOrders(waiting),
                  onTap: () => DefaultTabController.of(context).animateTo(2),
                  child: SurfaceCard(
                    padding: const EdgeInsets.all(AppSpace.md),
                    child: Row(
                      children: [
                        Icon(Icons.notifications_active_outlined, color: p.warn),
                        const SizedBox(width: AppSpace.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(l.waitingOrders(waiting), style: context.text.titleSmall),
                              Text(l.answerBuyersHint, style: context.text.bodySmall?.copyWith(color: p.textSecondary)),
                            ],
                          ),
                        ),
                        Icon(Icons.chevron_right_rounded, color: p.textTertiary),
                      ],
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      );
    });
  }
}

class _RealProducts extends StatelessWidget {
  const _RealProducts();

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final store = context.app.sellerRemote;
    final shop = store.shop;
    final limit = shop?.plan?.productLimit;
    return _remoteState(
      context,
      store,
      () => RefreshIndicator(
        onRefresh: store.load,
        child: ListView(
          padding: _listPadding(context),
          children: [
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                // At the plan's limit the button waits: the server would refuse anyway.
                onPressed: shop?.atLimit ?? false
                    ? null
                    : () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const RemoteProductEditScreen())),
                icon: const Icon(Icons.add_rounded),
                label: Text(l.addProduct),
              ),
            ),
            if (limit != null) ...[
              const SizedBox(height: AppSpace.sm),
              Text(
                '${l.productsOfLimit(shop!.productCount, limit)} · ${l.planName(shop.plan!.name(context.locale))}',
                textAlign: TextAlign.center,
                style: context.text.bodySmall?.copyWith(color: shop.atLimit ? context.palette.warn : context.palette.textSecondary),
              ),
            ],
            if (shop?.atLimit ?? false) ...[
              const SizedBox(height: AppSpace.sm),
              InfoNote(l.limitReached, icon: Icons.inventory_2_outlined),
            ],
            const SizedBox(height: AppSpace.md),
            if (store.products.isEmpty) EmptyState(icon: Icons.inventory_2_outlined, title: l.productsEmpty),
            for (final x in store.products) ...[_RealProductRow(product: x), const SizedBox(height: AppSpace.sm)],
          ],
        ),
      ),
    );
  }
}

class _RealProductRow extends StatelessWidget {
  const _RealProductRow({required this.product});

  final RemoteProduct product;

  Future<void> _act(BuildContext context, Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (context.mounted) context.showMessage(errorText(context.l10n, e));
    }
  }

  Future<void> _confirmDelete(BuildContext context) async {
    final l = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l.deleteProductQuestion),
        content: Text(l.deleteProductText),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l.cancel)),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: context.palette.danger),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(l.delete),
          ),
        ],
      ),
    );
    if (ok == true && context.mounted) await _act(context, () => context.app.sellerRemote.deleteProduct(product));
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final store = context.app.sellerRemote;
    final stockColor = product.stock == 0 ? p.danger : (product.stock <= 5 ? p.warn : p.textSecondary);
    final stockText = product.stock == 0 ? l.outOfStock : l.inStock(product.stock);
    return Opacity(
      opacity: product.visible && !product.moderated ? 1 : 0.6,
      child: Pressable(
        semanticLabel: product.title,
        onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => RemoteProductEditScreen(product: product))),
        child: SurfaceCard(
          padding: const EdgeInsets.fromLTRB(10, 10, 4, 10),
          child: Row(
            children: [
              SizedBox(
                width: 58,
                height: 58,
                child: product.photos.isEmpty
                    ? Container(
                        decoration: BoxDecoration(color: p.surfaceRaised, borderRadius: BorderRadius.circular(14)),
                        child: Icon(Icons.add_a_photo_outlined, color: p.textTertiary),
                      )
                    : NetPhoto(product.photos.first.thumbUrl, radius: 14),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(product.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.titleSmall),
                    const SizedBox(height: 2),
                    Text(formatTmt(product.price), style: context.text.bodyMedium),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            stockText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.text.bodySmall?.copyWith(color: stockColor),
                          ),
                        ),
                        if (product.photos.isEmpty) ...[
                          const SizedBox(width: 6),
                          Icon(Icons.hide_image_outlined, size: 14, color: p.warn),
                          const SizedBox(width: 3),
                          Flexible(
                            child: Text(l.statNoPhoto, maxLines: 1, style: context.text.bodySmall?.copyWith(color: p.warn)),
                          ),
                        ],
                        if (!product.visible && !product.moderated) ...[
                          const SizedBox(width: 6),
                          Icon(Icons.visibility_off_outlined, size: 14, color: p.textTertiary),
                          const SizedBox(width: 3),
                          Flexible(
                            child: Text(l.hidden, maxLines: 1, style: context.text.bodySmall?.copyWith(color: p.textTertiary)),
                          ),
                        ],
                      ],
                    ),
                    // Hidden by the platform owner after a complaint: why, in the seller's words.
                    if (product.moderated) ...[
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Icon(Icons.gpp_maybe_outlined, size: 14, color: p.danger),
                          const SizedBox(width: 3),
                          Flexible(
                            child: Text(l.moderatedLabel, maxLines: 1, style: context.text.bodySmall?.copyWith(color: p.danger)),
                          ),
                        ],
                      ),
                      if (product.moderationReason!.isNotEmpty)
                        Text(
                          l.moderatedReason(moderationReasonText(l, product.moderationReason!)),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.bodySmall?.copyWith(color: p.textSecondary),
                        ),
                    ],
                  ],
                ),
              ),
              PopupMenuButton<_ProductAction>(
                tooltip: l.editProduct,
                onSelected: (a) {
                  switch (a) {
                    case _ProductAction.edit:
                      Navigator.push(context, MaterialPageRoute<void>(builder: (_) => RemoteProductEditScreen(product: product)));
                    case _ProductAction.toggle:
                      _act(context, () async {
                        await store.setVisible(product, !product.visible);
                        if (product.visible && context.mounted) context.showMessage(l.hiddenHint);
                      });
                    case _ProductAction.delete:
                      _confirmDelete(context);
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(value: _ProductAction.edit, child: Text(l.editProduct)),
                  // A product hidden by the owner can't be shown again by the seller.
                  PopupMenuItem(value: _ProductAction.toggle, enabled: !product.moderated, child: Text(product.visible ? l.hide : l.show)),
                  PopupMenuItem(
                    value: _ProductAction.delete,
                    child: Text(l.delete, style: TextStyle(color: p.danger)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The shop's orders on the server: "in work" first (new, confirmed, on the way), page by page.
class _RealOrders extends StatefulWidget {
  const _RealOrders();

  @override
  State<_RealOrders> createState() => _RealOrdersState();
}

class _RealOrdersState extends State<_RealOrders> {
  ShopOrdersFilter _filter = ShopOrdersFilter.active;
  late final _list = OrdersList(load: _load);

  Future<Paged<RemoteOrderSummary>> _load(int offset) => context.app.ordersApi.shopOrders(_filter, offset: offset);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _list.reload();
    });
  }

  @override
  void dispose() {
    _list.dispose();
    super.dispose();
  }

  Future<void> _reloadAll() async {
    final watch = context.app.sellerOrders;
    await Future.wait([_list.reload(), watch.refresh()]);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final filters = {
      ShopOrdersFilter.active: l.filterActive,
      ShopOrdersFilter.created: l.statusNew,
      ShopOrdersFilter.delivered: l.statusDelivered,
      ShopOrdersFilter.cancelled: l.statusCancelled,
      ShopOrdersFilter.all: l.filterAll,
    };
    return ListenableBuilder(
      listenable: _list,
      builder: (context, _) => _list.build(
        context,
        header: SizedBox(
          height: 48,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final e in filters.entries)
                Padding(
                  padding: const EdgeInsets.only(right: 8, bottom: 8),
                  child: ChoiceChip(
                    label: Text(e.value),
                    selected: _filter == e.key,
                    showCheckmark: false,
                    labelStyle: _filter == e.key ? context.text.labelMedium?.copyWith(color: p.accent) : null,
                    onSelected: (_) {
                      setState(() => _filter = e.key);
                      _list.reload();
                    },
                  ),
                ),
            ],
          ),
        ),
        empty: EmptyState(icon: Icons.receipt_long_outlined, title: l.ordersEmpty),
        onOpen: (order) => openRemoteOrder(context, order.id, forShop: true, onChanged: _reloadAll),
      ),
    );
  }
}

class _RealShopProfile extends StatefulWidget {
  const _RealShopProfile();

  @override
  State<_RealShopProfile> createState() => _RealShopProfileState();
}

class _RealShopProfileState extends State<_RealShopProfile> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _description = TextEditingController();
  final _market = TextEditingController();
  final _hours = TextEditingController();
  final _phone = TextEditingController();
  final _legal = TextEditingController();
  final _returns = TextEditingController();
  String? _filledFor;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_name, _description, _market, _hours, _phone, _legal, _returns]) {
      c.dispose();
    }
    super.dispose();
  }

  void _fill(ShopProfile shop) {
    if (_filledFor == shop.id) return;
    _filledFor = shop.id;
    _name.text = shop.name;
    _description.text = shop.description;
    _market.text = shop.address;
    _hours.text = shop.hours;
    _phone.text = shop.phone.isEmpty ? '+993 ' : formatPhone(shop.phone);
    _legal.text = shop.legalName;
    _returns.text = shop.returnPolicy;
  }

  Future<void> _run(Future<void> Function() action, String done) async {
    setState(() => _busy = true);
    try {
      await action();
      if (mounted) context.showMessage(done);
    } catch (e) {
      if (mounted) context.showMessage(errorText(context.l10n, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final store = context.app.sellerRemote;
    String? required(String? v) => (v == null || v.trim().isEmpty) ? l.requiredField : null;
    const gap = SizedBox(height: AppSpace.md);
    return _remoteState(context, store, () {
      final shop = store.shop!;
      _fill(shop);
      return Form(
        key: _form,
        child: ListView(
          padding: _listPadding(context),
          children: [
            // Day 8: the owner's "verified trader" mark, as buyers see it.
            if (shop.verified) ...[const Align(alignment: Alignment.centerLeft, child: VerifiedBadge(showLabel: true)), gap],
            // Day 8: the shop's link and QR code for the market and social networks.
            if (shop.code != null) ...[
              Pressable(
                semanticLabel: l.shopLinkTitle,
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => ShopLinkScreen(shopName: shop.name, code: shop.code!),
                  ),
                ),
                child: SurfaceCard(
                  padding: const EdgeInsets.all(AppSpace.md),
                  child: Row(
                    children: [
                      Icon(Icons.qr_code_2_rounded, color: p.accent, size: 32),
                      const SizedBox(width: AppSpace.md),
                      Expanded(child: Text(l.shopLinkTitle, style: context.text.titleSmall)),
                      Icon(Icons.chevron_right_rounded, color: p.textTertiary),
                    ],
                  ),
                ),
              ),
              gap,
            ],
            SurfaceCard(
              padding: const EdgeInsets.all(AppSpace.md),
              child: Row(
                children: [
                  SizedBox(
                    width: 56,
                    height: 56,
                    child: shop.logoUrl == null
                        ? Container(
                            decoration: BoxDecoration(color: p.surfaceRaised, borderRadius: BorderRadius.circular(18)),
                            child: Icon(Icons.storefront_outlined, color: p.textTertiary),
                          )
                        : NetPhoto(shop.logoUrl!, radius: 18),
                  ),
                  const SizedBox(width: AppSpace.md),
                  Expanded(child: Text(l.logo, style: context.text.titleSmall)),
                  OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () async {
                            final picked = await pickPhotos(context, max: 1);
                            if (picked.isNotEmpty && mounted) await _run(() => store.uploadLogo(picked.first), l.saved);
                          },
                    child: Text(shop.logoUrl == null ? l.addPhoto : l.replace),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpace.lg),
            TextFormField(
              controller: _name,
              decoration: InputDecoration(labelText: l.shopName, counterText: ''),
              validator: required,
              maxLength: 80,
            ),
            gap,
            TextFormField(
              controller: _description,
              decoration: InputDecoration(labelText: l.shopDescription),
              minLines: 2,
              maxLines: 5,
              maxLength: 600,
            ),
            gap,
            TextFormField(
              controller: _market,
              decoration: InputDecoration(labelText: l.marketAddress, counterText: ''),
              maxLength: 160,
            ),
            gap,
            TextFormField(
              controller: _hours,
              decoration: InputDecoration(labelText: l.workingHours, hintText: '09:00–19:00', counterText: ''),
              maxLength: 60,
            ),
            gap,
            TextFormField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(labelText: l.phone),
            ),
            gap,
            TextFormField(
              controller: _legal,
              decoration: InputDecoration(labelText: l.legalName, counterText: ''),
              maxLength: 120,
            ),
            gap,
            TextFormField(
              controller: _returns,
              decoration: InputDecoration(labelText: l.returnPolicy),
              minLines: 2,
              maxLines: 5,
              maxLength: 1000,
            ),
            const SizedBox(height: AppSpace.lg),
            FilledButton(
              onPressed: _busy
                  ? null
                  : () {
                      if (!_form.currentState!.validate()) return;
                      _run(
                        () => store.saveShop({
                          'name': _name.text.trim(),
                          'description': _description.text.trim(),
                          'address': _market.text.trim(),
                          'hours': _hours.text.trim(),
                          'phone': _phone.text.trim(),
                          'legalName': _legal.text.trim(),
                          'returnPolicy': _returns.text.trim(),
                        }),
                        l.saved,
                      );
                    },
              child: Text(l.save),
            ),
          ],
        ),
      );
    });
  }
}

/// The seller's figures from the server: views, orders by day and status, money of handed-over
/// orders, rating, the most viewed and most ordered products.
class _SellerFigures extends StatefulWidget {
  const _SellerFigures();

  @override
  State<_SellerFigures> createState() => _SellerFiguresState();
}

class _SellerFiguresState extends State<_SellerFigures> {
  SellerStats? _stats;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        final stats = await context.app.sellerRemote.stats();
        if (mounted) setState(() => _stats = stats);
      } catch (_) {
        // The figures are extra: the rest of the overview works without them.
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final s = _stats;
    if (s == null) return const SizedBox.shrink();
    Widget top(String title, List<TopProduct> items, String Function(int) value) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: AppSpace.xl),
        Text(title, style: context.text.titleLarge),
        const SizedBox(height: AppSpace.sm),
        SurfaceCard(
          padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
          // List rows need a Material of their own over the card's colour.
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              children: [
                for (final (i, x) in items.indexed)
                  ListTile(
                    dense: true,
                    leading: SizedBox(
                      width: 40,
                      height: 40,
                      child: x.photoUrl == null
                          ? DecoratedBox(
                              decoration: BoxDecoration(color: p.surfaceRaised, borderRadius: BorderRadius.circular(10)),
                              child: Center(child: Text('${i + 1}', style: context.text.labelLarge)),
                            )
                          : NetPhoto(x.photoUrl!, radius: 10),
                    ),
                    title: Text(x.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: Text(value(x.value), style: context.text.labelLarge?.copyWith(color: p.textSecondary)),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: AppSpace.md),
        LayoutBuilder(
          builder: (context, c) {
            final columns = c.maxWidth >= 560 ? 4 : 2;
            final width = (c.maxWidth - (columns - 1) * AppSpace.md) / columns;
            return Wrap(
              spacing: AppSpace.md,
              runSpacing: AppSpace.md,
              children: [
                for (final (label, value, icon) in [
                  (l.statViews, formatNumber(s.views), null),
                  (l.statOrdersTotal, formatNumber(s.ordersTotal), null),
                  (l.sellerRevenueMonth, formatTmt(s.revenueMonth), null),
                  (
                    l.statRating,
                    s.rating == null ? '—' : '${s.rating!.toStringAsFixed(1)} (${s.ratingCount})',
                    s.rating == null ? null : Icons.star_rounded,
                  ),
                ])
                  SizedBox(
                    width: width,
                    child: _StatTile(label: label, value: value, icon: icon),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: AppSpace.sm),
        Text(
          l.ordersStatusLine(s.ordersNew, s.ordersInWork, s.ordersDelivered, s.ordersCancelled),
          style: context.text.bodySmall?.copyWith(color: p.textSecondary),
        ),
        const SizedBox(height: AppSpace.xl),
        Text(l.ordersByDayTitle, style: context.text.titleLarge),
        const SizedBox(height: AppSpace.md),
        SurfaceCard(child: DailyColumns(days: s.ordersByDay)),
        if (s.topViewed.isNotEmpty) top(l.topViewedTitle, s.topViewed, (n) => l.viewsShort(n)),
        if (s.topOrdered.isNotEmpty) top(l.topOrderedTitle, s.topOrdered, (n) => l.piecesShort(n)),
      ],
    );
  }
}

/// The shop's reviews: what buyers wrote, and the shop's one answer to each.
class _RealReviews extends StatefulWidget {
  const _RealReviews({required this.unanswered});

  final ValueNotifier<int> unanswered;

  @override
  State<_RealReviews> createState() => _RealReviewsState();
}

class _RealReviewsState extends State<_RealReviews> with AutomaticKeepAliveClientMixin {
  bool _onlyWaiting = false;
  List<ReviewInfo> _items = const [];
  bool _hasMore = false;
  bool _loading = true;
  Object? _error;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load({bool more = false}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await context.reviewsApi.mine(offset: more ? _items.length : 0, unanswered: _onlyWaiting);
      if (!mounted) return;
      setState(() {
        _items = more ? [..._items, ...page.items] : page.items;
        _hasMore = page.hasMore;
      });
      widget.unanswered.value = page.unanswered;
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _reply(ReviewInfo review) async {
    final l = context.l10n;
    final answered = await showReplySheet(context, review);
    if (answered == null || !mounted) return;
    context.showMessage(l.replySent);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l = context.l10n;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: _listPadding(context),
        children: [
          // A Wrap, not a Row: long Turkmen labels move to a second line instead of overflowing.
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              ChoiceChip(
                label: Text(l.filterAll),
                selected: !_onlyWaiting,
                onSelected: (_) {
                  setState(() => _onlyWaiting = false);
                  _load();
                },
              ),
              ValueListenableBuilder<int>(
                valueListenable: widget.unanswered,
                builder: (context, waiting, _) => ChoiceChip(
                  label: Text(l.reviewsWaiting(waiting)),
                  selected: _onlyWaiting,
                  onSelected: (_) {
                    setState(() => _onlyWaiting = true);
                    _load();
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.md),
          if (_error != null && _items.isEmpty)
            EmptyState(
              icon: Icons.cloud_off_rounded,
              title: l.loadFailed,
              hint: errorText(l, _error!),
              actionLabel: l.retry,
              onAction: _load,
            ),
          if (!_loading && _error == null && _items.isEmpty) EmptyState(icon: Icons.rate_review_outlined, title: l.reviewsEmpty),
          for (final r in _items) ...[
            ReviewTile(review: r),
            if (r.canReply)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => _reply(r),
                  icon: const Icon(Icons.reply_rounded, size: 18),
                  label: Text(l.replyAction),
                ),
              ),
            if (r.orderNumber != null)
              Padding(
                padding: const EdgeInsets.only(left: AppSpace.xs, bottom: AppSpace.xs),
                child: Text(
                  l.orderNumber('${r.orderNumber}'),
                  style: context.text.bodySmall?.copyWith(color: context.palette.textTertiary),
                ),
              ),
            const SizedBox(height: AppSpace.sm),
          ],
          if (_hasMore)
            Center(
              child: TextButton(onPressed: _loading ? null : () => _load(more: true), child: Text(l.showMore)),
            ),
          if (_loading && _items.isEmpty)
            const Padding(
              padding: EdgeInsets.all(AppSpace.xl),
              child: Center(child: CircularProgressIndicator()),
            ),
        ],
      ),
    );
  }
}
