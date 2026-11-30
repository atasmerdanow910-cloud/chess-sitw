import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../core/format/money.dart';
import '../../core/theme/tokens.dart';
import '../../data/catalog.dart';
import '../../data/models.dart';
import '../../ui/api_errors.dart';
import '../../ui/cards.dart';
import '../../ui/common.dart';
import '../reviews/reviews_ui.dart';
import '../../ui/favorite_button.dart';
import '../../ui/report_sheet.dart';
import '../../data/chat_remote.dart' show ReportTarget;
import '../chat/chat_screen.dart';

/// Shop page: logo, name, rating, description, market and hours, the phone on request,
/// and all products of the shop, loaded page by page.
class ShopScreen extends StatefulWidget {
  const ShopScreen({super.key, required this.shop});

  final Shop shop;

  @override
  State<ShopScreen> createState() => _ShopScreenState();
}

class _ShopScreenState extends State<ShopScreen> {
  late Shop _shop = widget.shop;
  final _scroll = ScrollController();
  final List<Product> _products = [];
  bool _loading = true;
  bool _loadingMore = false;
  bool _moreFailed = false;
  bool _hasMore = false;
  int? _total;
  Object? _error;
  bool _phoneBusy = false;

  CatalogSource get _catalog => context.app.catalog;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.hasClients && _scroll.position.extentAfter < 600) _loadMore();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([_catalog.shop(widget.shop.id), _catalog.products(ProductQuery(shopId: widget.shop.id))]);
      if (!mounted) return;
      final page = results[1] as Paged<Product>;
      setState(() {
        _shop = results[0] as Shop;
        _products
          ..clear()
          ..addAll(page.items);
        _hasMore = page.hasMore;
        _total = page.total;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadMore() async {
    if (!_hasMore || _loading || _loadingMore) return;
    setState(() {
      _loadingMore = true;
      _moreFailed = false;
    });
    try {
      final page = await _catalog.products(ProductQuery(shopId: widget.shop.id, offset: _products.length));
      if (!mounted) return;
      setState(() {
        _products.addAll(page.items);
        _hasMore = page.hasMore;
      });
    } catch (_) {
      if (mounted) setState(() => _moreFailed = true);
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  /// The phone is given to signed-in users only (fewer numbers for spammers to collect).
  Future<void> _showPhone() async {
    final l = context.l10n;
    final app = context.app;
    if (_catalog.remote && !app.auth.signedIn) {
      askToSignIn(context, l.signInForPhone);
      return;
    }
    setState(() => _phoneBusy = true);
    try {
      final phone = await _catalog.shopPhone(_shop.id);
      if (!mounted || phone == null) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l.shopPhone),
          content: SelectableText(formatPhone(phone), style: context.text.headlineSmall),
          actions: [
            TextButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: phone));
                if (context.mounted) context.showMessage(l.copied);
              },
              icon: const Icon(Icons.copy_rounded, size: 18),
              label: Text(l.copy),
            ),
            FilledButton(onPressed: () => Navigator.pop(context), child: Text(l.continueButton)),
          ],
        ),
      );
    } catch (e) {
      if (mounted) context.showMessage(errorText(l, e));
    } finally {
      if (mounted) setState(() => _phoneBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final shop = _shop;
    final description = shop.description(context.locale);
    return PageScaffold(
      title: shop.name,
      actions: [
        IconButton(
          tooltip: l.report,
          onPressed: () => showReportSheet(context, target: ReportTarget.shop, targetId: shop.id),
          icon: const Icon(Icons.flag_outlined),
        ),
        const SizedBox(width: 4),
      ],
      body: RefreshIndicator(
        onRefresh: _load,
        child: CustomScrollView(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, 0),
                child: SurfaceCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          ShopAvatar(shop, size: 64),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(shop.name, style: context.text.titleLarge),
                                const SizedBox(height: 4),
                                RatingRow(rating: shop.rating, reviews: shop.reviews),
                                if (shop.verified) ...[const SizedBox(height: 6), const VerifiedBadge(showLabel: true)],
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (description.isNotEmpty) ...[
                        const SizedBox(height: AppSpace.lg),
                        Text(description, style: context.text.bodyMedium?.copyWith(color: p.textSecondary)),
                      ],
                      const SizedBox(height: AppSpace.md),
                      if (shop.market.isNotEmpty) ...[
                        _InfoLine(icon: Icons.place_outlined, label: l.address, value: shop.market),
                        const SizedBox(height: 6),
                      ],
                      if (shop.hours.isNotEmpty) ...[
                        _InfoLine(icon: Icons.schedule_rounded, label: l.workingHours, value: shop.hours),
                        const SizedBox(height: 6),
                      ],
                      if (shop.legalName.isNotEmpty) ...[
                        _InfoLine(icon: Icons.badge_outlined, label: l.shopLegalName, value: shop.legalName),
                        const SizedBox(height: 6),
                      ],
                      if (shop.returnPolicy.isNotEmpty) ...[
                        _InfoLine(icon: Icons.assignment_return_outlined, label: l.returnPolicy, value: shop.returnPolicy),
                        const SizedBox(height: 6),
                      ],
                      const SizedBox(height: AppSpace.md),
                      // One under the other at full width: side by side, "Показать телефон" did not fit a narrow phone.
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: () => openChatWith(context, shop.id),
                          icon: const Icon(Icons.chat_bubble_outline_rounded, size: 20),
                          label: Text(l.chatWithSeller),
                        ),
                      ),
                      if (shop.hasPhone) ...[
                        const SizedBox(height: AppSpace.sm),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: _phoneBusy ? null : _showPhone,
                            icon: const Icon(Icons.call_outlined, size: 20),
                            label: Text(l.showPhone),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            // Day 8: what buyers say about the shop.
            SliverToBoxAdapter(
              child: ReviewsSection(
                key: ValueKey('shop-reviews-${shop.id}'),
                title: shop.name,
                load: (offset, limit) => context.reviewsApi.shop(shop.id, offset: offset, limit: limit),
              ),
            ),
            SliverToBoxAdapter(child: SectionHeader(_total == null ? l.productsTab : l.productsCount(_total!))),
            if (_loading && _products.isEmpty)
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
                sliver: productGridSkeleton(),
              )
            else if (_error != null && _products.isEmpty)
              SliverToBoxAdapter(
                child: EmptyState(
                  icon: Icons.cloud_off_rounded,
                  title: l.loadFailed,
                  hint: errorText(l, _error!),
                  actionLabel: l.retry,
                  onAction: _load,
                ),
              )
            else if (_products.isEmpty)
              SliverToBoxAdapter(
                child: EmptyState(icon: Icons.inventory_2_outlined, title: l.productsEmpty),
              )
            else ...[
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
                sliver: productGrid(_products),
              ),
              SliverToBoxAdapter(
                child: LoadMoreFooter(loading: _loadingMore, failed: _moreFailed, onRetry: _loadMore),
              ),
            ],
            SliverToBoxAdapter(child: SizedBox(height: AppSpace.xxl + MediaQuery.paddingOf(context).bottom)),
          ],
        ),
      ),
    );
  }
}

class _InfoLine extends StatelessWidget {
  const _InfoLine({required this.icon, required this.label, required this.value});

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      label: '$label: $value',
      excludeSemantics: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: p.textTertiary),
          const SizedBox(width: 8),
          Expanded(child: Text(value, style: context.text.bodyMedium)),
        ],
      ),
    );
  }
}
