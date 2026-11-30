import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../core/format/money.dart';
import '../../core/theme/tokens.dart';
import '../../data/owner_remote.dart';
import '../../ui/common.dart';
import 'owner_broadcasts.dart';
import 'owner_catalog.dart';
import 'owner_common.dart';
import 'owner_invites_screen.dart';
import 'owner_reports.dart';
import 'owner_settings.dart';
import 'owner_shops.dart';

/// The platform owner's panel (spec, section 4): figures, shops and their payments, complaints,
/// and the rest — users, tariffs, settings, categories, banners, invites. Everything here is
/// checked on the server as well: only an owner account gets an answer.
class OwnerPanelScreen extends StatefulWidget {
  const OwnerPanelScreen({super.key, this.initialTab = 0});

  /// 0 overview, 1 shops, 2 complaints, 3 more.
  final int initialTab;

  @override
  State<OwnerPanelScreen> createState() => _OwnerPanelScreenState();
}

class _OwnerPanelScreenState extends State<OwnerPanelScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 4, vsync: this, initialIndex: widget.initialTab);

  /// The shops tab opens with this filter when the overview sends the owner there.
  final _shopFilter = ValueNotifier(ShopFilter.all);

  @override
  void dispose() {
    _tabs.dispose();
    _shopFilter.dispose();
    super.dispose();
  }

  void _openShops(ShopFilter filter) {
    _shopFilter.value = filter;
    _tabs.animateTo(1);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    return PageScaffold(
      title: l.ownerPanel,
      body: Column(
        children: [
          TabBar(
            controller: _tabs,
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
              Tab(height: 38, text: l.ownerOverview),
              Tab(height: 38, text: l.ownerShops),
              Tab(height: 38, text: l.ownerReports),
              Tab(height: 38, text: l.ownerMore),
            ],
          ),
          const SizedBox(height: AppSpace.sm),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: [
                _Overview(onShops: _openShops, onReports: () => _tabs.animateTo(2)),
                OwnerShopsTab(filter: _shopFilter),
                const OwnerReportsTab(),
                const _More(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Overview extends StatelessWidget {
  const _Overview({required this.onShops, required this.onReports});

  final void Function(ShopFilter filter) onShops;
  final VoidCallback onReports;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    return OwnerLoader<OwnerStats>(
      load: () => context.ownerApi.stats(),
      builder: (context, s, reload) => RefreshIndicator(
        onRefresh: reload,
        child: ListView(
          padding: ownerListPadding(context),
          children: [
            // What needs the owner today, first.
            if (s.openReports > 0) ...[
              OwnerMenuRow(icon: Icons.flag_rounded, color: p.danger, title: l.reportsWaiting(s.openReports), onTap: onReports),
              const SizedBox(height: AppSpace.sm),
            ],
            if (s.shopsEnding + s.shopsGrace > 0) ...[
              OwnerMenuRow(
                icon: Icons.payments_outlined,
                color: p.warn,
                title: l.shopsToPay(s.shopsEnding + s.shopsGrace),
                trailing: null,
                onTap: () => onShops(s.shopsGrace > 0 ? ShopFilter.grace : ShopFilter.ending),
              ),
              const SizedBox(height: AppSpace.sm),
            ],
            if (s.openReports == 0 && s.shopsEnding + s.shopsGrace == 0) ...[
              InfoNote(l.noReports, icon: Icons.check_circle_outline_rounded),
              const SizedBox(height: AppSpace.sm),
            ],
            const SizedBox(height: AppSpace.md),
            OwnerTileGrid(
              children: [
                OwnerStatTile(
                  label: l.statRevenueMonth,
                  value: formatTmt(s.revenueThisMonth),
                  caption: l.statRevenueLastMonth(formatTmt(s.revenueLastMonth)),
                ),
                OwnerStatTile(
                  label: l.statOrdersToday,
                  value: formatNumber(s.ordersToday),
                  caption: '${l.statOrdersWeek}: ${formatNumber(s.ordersWeek)}',
                ),
                OwnerStatTile(label: l.statUsers, value: formatNumber(s.users), caption: l.statNewToday(s.newUsersToday)),
                OwnerStatTile(
                  label: l.ownerShops,
                  value: formatNumber(s.shops),
                  caption: '${l.subStatePaid}: ${formatNumber(s.shopsPaid + s.shopsEnding)}',
                  onTap: () => onShops(ShopFilter.all),
                ),
              ],
            ),
            const SizedBox(height: AppSpace.xl),
            Text(l.ordersByDayTitle, style: context.text.titleLarge),
            const SizedBox(height: AppSpace.md),
            SurfaceCard(child: DailyColumns(days: s.ordersByDay)),
            if (s.deliveredMonthAmount > 0) ...[
              const SizedBox(height: AppSpace.sm),
              Text(
                l.statDeliveredMonth(formatTmt(s.deliveredMonthAmount)),
                style: context.text.bodySmall?.copyWith(color: p.textSecondary),
              ),
            ],
            const SizedBox(height: AppSpace.xl),
            Text(l.ownerShops, style: context.text.titleLarge),
            const SizedBox(height: AppSpace.md),
            // Shops by paying state: a short table, each row opens the list filtered.
            SurfaceCard(
              padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
              // Rows tap with a ripple: they need a Material of their own over the card's colour.
              child: Material(
                type: MaterialType.transparency,
                child: Column(
                  children: [
                    for (final (filter, state, count) in [
                      (ShopFilter.paid, SubscriptionState.paid, s.shopsPaid),
                      (ShopFilter.ending, SubscriptionState.ending, s.shopsEnding),
                      (ShopFilter.grace, SubscriptionState.grace, s.shopsGrace),
                      (ShopFilter.expired, SubscriptionState.expired, s.shopsExpired),
                      (ShopFilter.blocked, SubscriptionState.blocked, s.shopsBlocked),
                      (ShopFilter.pending, SubscriptionState.pending, s.shopsPending),
                    ])
                      ListTile(
                        dense: true,
                        onTap: () => onShops(filter),
                        title: Align(
                          alignment: Alignment.centerLeft,
                          child: SubscriptionBadge(SubscriptionInfo(state: state)),
                        ),
                        trailing: Text(
                          formatNumber(count),
                          style: context.text.titleSmall?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppSpace.xl),
            Text(l.revenueByMonthTitle, style: context.text.titleLarge),
            const SizedBox(height: AppSpace.md),
            SurfaceCard(child: MonthBars(months: s.revenueByMonth)),
          ],
        ),
      ),
    );
  }
}

class _More extends StatelessWidget {
  const _More();

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    void open(Widget screen) => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => screen));
    final rows = [
      (Icons.person_add_alt_1_outlined, l.inviteSeller, () => open(const OwnerInvitesScreen())),
      (Icons.people_alt_outlined, l.statUsers, () => open(const OwnerUsersScreen())),
      (Icons.sell_outlined, l.ownerPlans, () => open(const OwnerPlansScreen())),
      (Icons.tune_rounded, l.ownerSettings, () => open(const OwnerSettingsScreen())),
      (Icons.category_outlined, l.categories, () => open(const OwnerCategoriesScreen())),
      (Icons.view_carousel_outlined, l.ownerBanners, () => open(const OwnerBannersScreen())),
      (Icons.campaign_outlined, l.ownerBroadcasts, () => open(const OwnerBroadcastsScreen())),
      (Icons.visibility_off_outlined, l.hiddenProducts, () => open(const HiddenProductsScreen())),
    ];
    return ListView(
      padding: ownerListPadding(context),
      children: [
        for (final (icon, title, onTap) in rows) ...[
          OwnerMenuRow(icon: icon, title: title, onTap: onTap),
          const SizedBox(height: AppSpace.sm),
        ],
      ],
    );
  }
}
