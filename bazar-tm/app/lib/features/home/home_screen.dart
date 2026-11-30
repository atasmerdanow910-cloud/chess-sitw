import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../core/theme/glass.dart';
import '../../core/theme/tokens.dart';
import '../../data/catalog.dart';
import '../../data/directory.dart';
import '../../data/models.dart';
import '../../ui/api_errors.dart';
import '../../ui/cards.dart';
import '../../ui/common.dart';
import '../../ui/photos.dart';
import '../announcements/announcements_screen.dart';
import '../shell/root_shell.dart';
import '../shop/shop_screen.dart';

/// Home: greeting, search pill, banners, categories, popular shops, new products.
/// Everything below the banners comes from the catalog in one request (one round trip on a slow network).
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  HomeData? _data;
  Object? _error;
  bool _loading = false;
  Listenable? _changes;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_changes == null && _data == null && !_loading) {
      _changes = context.app.catalog.changes?..addListener(_load);
      _load();
    }
  }

  @override
  void dispose() {
    _changes?.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final catalog = context.app.catalog;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await catalog.home();
      if (mounted) setState(() => _data = data);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final data = _data;
    final categories = data?.categories ?? Directory.categories;
    return RefreshIndicator(
      onRefresh: _load,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.lg, 0),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(color: p.accentFill, borderRadius: BorderRadius.circular(AppRadii.sm)),
                      child: const Icon(Icons.storefront_rounded, color: Colors.white, size: 22),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(l.greeting, style: context.text.bodySmall?.copyWith(color: p.textSecondary)),
                          Text(l.appName, style: context.text.titleLarge),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, 0),
              child: Pressable(
                semanticLabel: l.searchHint,
                onTap: () => context.openCatalog(focusSearch: true),
                child: GlassSurface(
                  radius: AppRadii.md,
                  shadow: false,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
                  child: Row(
                    children: [
                      Icon(Icons.search_rounded, color: p.textSecondary),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(l.searchHint, style: context.text.bodyLarge?.copyWith(color: p.textTertiary)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          // Day 8: new messages from the platform owner, one tap to read them.
          SliverToBoxAdapter(
            child: ListenableBuilder(
              listenable: context.app.announcements,
              builder: (context, _) {
                final unread = context.app.announcements.unread;
                if (unread == 0) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.lg, 0),
                  child: Pressable(
                    semanticLabel: l.newAnnouncements(unread),
                    onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const AnnouncementsScreen())),
                    child: SurfaceCard(
                      padding: const EdgeInsets.all(AppSpace.md),
                      child: Row(
                        children: [
                          Icon(Icons.campaign_outlined, color: p.accent),
                          const SizedBox(width: AppSpace.md),
                          Expanded(child: Text(l.newAnnouncements(unread), style: context.text.titleSmall)),
                          Icon(Icons.chevron_right_rounded, color: p.textTertiary),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          SliverToBoxAdapter(child: _Banners(owned: data?.banners ?? const [])),
          SliverToBoxAdapter(child: SectionHeader(l.categories)),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 92,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
                itemCount: categories.length,
                separatorBuilder: (_, _) => const SizedBox(width: 6),
                itemBuilder: (context, i) => _CategoryTile(category: categories[i]),
              ),
            ),
          ),
          if (data == null && _error != null)
            SliverToBoxAdapter(
              child: EmptyState(
                icon: Icons.cloud_off_rounded,
                title: l.loadFailed,
                hint: errorText(l, _error!),
                actionLabel: l.retry,
                onAction: _load,
              ),
            )
          else ...[
            if (data == null || data.popularShops.isNotEmpty) ...[
              SliverToBoxAdapter(
                child: SectionHeader(l.popularShops, actionLabel: l.seeAll, onAction: () => context.openCatalog(shops: true)),
              ),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 94,
                  child: data == null
                      ? ListView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
                          children: const [
                            SizedBox(width: 280, child: Skeleton(height: 94, radius: AppRadii.lg)),
                            SizedBox(width: 10),
                            SizedBox(width: 280, child: Skeleton(height: 94, radius: AppRadii.lg)),
                          ],
                        )
                      : ListView.separated(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
                          itemCount: data.popularShops.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 10),
                          itemBuilder: (context, i) => ShopCard(shop: data.popularShops[i], width: 280),
                        ),
                ),
              ),
            ],
            SliverToBoxAdapter(
              child: SectionHeader(l.newProducts, actionLabel: l.seeAll, onAction: () => context.openCatalog()),
            ),
            if (data != null && data.newProducts.isEmpty)
              SliverToBoxAdapter(
                child: EmptyState(icon: Icons.inventory_2_outlined, title: l.productsEmpty),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
                sliver: data == null ? productGridSkeleton() : productGrid(data.newProducts),
              ),
          ],
          SliverToBoxAdapter(child: SizedBox(height: navBarSpace(context))),
        ],
      ),
    );
  }
}

class _CategoryTile extends StatelessWidget {
  const _CategoryTile({required this.category});

  final Category category;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Pressable(
      semanticLabel: category.name(context.locale),
      onTap: () => context.openCatalog(categoryId: category.id),
      child: SizedBox(
        width: 84,
        child: Column(
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: category.color.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(AppRadii.md),
                border: Border.all(color: p.line),
              ),
              child: Icon(category.icon, color: category.color),
            ),
            const SizedBox(height: 6),
            // Long names ("Электроника", "Çagalar üçin") shrink a little instead of being cut.
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(category.name(context.locale), maxLines: 1, style: context.text.labelMedium?.copyWith(color: p.textSecondary)),
            ),
          ],
        ),
      ),
    );
  }
}

class _Banners extends StatefulWidget {
  const _Banners({required this.owned});

  /// The platform owner's banners; until there are some, the app's own three are shown.
  final List<HomeBanner> owned;

  @override
  State<_Banners> createState() => _BannersState();
}

class _BannersState extends State<_Banners> {
  final _controller = PageController(viewportFraction: 0.9);
  int _page = 0;

  @override
  void didUpdateWidget(covariant _Banners old) {
    super.didUpdateWidget(old);
    if (old.owned.length != widget.owned.length && _page > 0) {
      _page = 0;
      if (_controller.hasClients) _controller.jumpToPage(0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _open(HomeBanner banner) async {
    if (banner.categoryId != null) {
      context.openCatalog(categoryId: banner.categoryId);
      return;
    }
    final shopId = banner.shopId;
    if (shopId == null) return;
    final navigator = Navigator.of(context);
    try {
      final shop = await context.app.catalog.shop(shopId);
      await navigator.push(MaterialPageRoute<void>(builder: (_) => ShopScreen(shop: shop)));
    } catch (e) {
      if (mounted) context.showMessage(errorText(context.l10n, e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final owned = widget.owned;
    final builtIn = [
      (l.bannerTitle1, l.bannerText1, Icons.local_shipping_rounded, const Color(0xFF12845A)),
      (l.bannerTitle2, l.bannerText2, Icons.verified_user_rounded, const Color(0xFF5B4BD6)),
      (l.bannerTitle3, l.bannerText3, Icons.payments_rounded, const Color(0xFFB7791F)),
    ];
    final count = owned.isNotEmpty ? owned.length : builtIn.length;
    return LayoutBuilder(
      builder: (context, c) {
        // The owner's pictures are 2:1; the page is 90% of the width with 5 px on each side.
        final height = ((c.maxWidth * 0.9 - 10) / 2).clamp(120.0, 240.0);
        return Column(
          children: [
            const SizedBox(height: AppSpace.lg),
            SizedBox(
              height: height,
              child: PageView.builder(
                controller: _controller,
                itemCount: count,
                onPageChanged: (i) => setState(() => _page = i),
                itemBuilder: (context, i) {
                  if (owned.isNotEmpty) {
                    final banner = owned[i];
                    final linked = banner.shopId != null || banner.categoryId != null;
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      child: Semantics(
                        label: banner.title.isEmpty ? l.appName : banner.title,
                        button: linked,
                        excludeSemantics: true,
                        child: GestureDetector(
                          onTap: linked ? () => _open(banner) : null,
                          child: NetPhoto(banner.imageUrl, radius: AppRadii.lg),
                        ),
                      ),
                    );
                  }
                  final (title, text, icon, color) = builtIn[i];
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(AppRadii.lg),
                        gradient: LinearGradient(colors: [color, Color.lerp(color, Colors.black, 0.35)!]),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: context.text.titleMedium?.copyWith(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w800,
                                      height: 1.2,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    text,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: context.text.bodySmall?.copyWith(color: Colors.white.withValues(alpha: 0.85)),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            Icon(icon, color: Colors.white.withValues(alpha: 0.9), size: 46),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < count; i++)
                  AnimatedContainer(
                    duration: AppMotion.of(context, AppMotion.normal),
                    curve: AppMotion.easeOut,
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    width: i == _page ? 18 : 6,
                    height: 6,
                    decoration: BoxDecoration(color: i == _page ? p.accent : p.lineStrong, borderRadius: BorderRadius.circular(3)),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}
