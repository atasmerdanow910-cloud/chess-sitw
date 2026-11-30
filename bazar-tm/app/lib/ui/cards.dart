import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../core/theme/tokens.dart';
import '../data/directory.dart';
import '../data/models.dart';
import '../features/product/product_screen.dart';
import '../features/shop/shop_screen.dart';
import 'common.dart';
import 'favorite_button.dart';

/// Product tile used in grids: photo, favorite toggle, "new" or "sold out" badge, price, title, shop.
class ProductCard extends StatelessWidget {
  const ProductCard({super.key, required this.product});

  final Product product;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l = context.l10n;
    final shop = Directory.shop(product.shopId);
    final favorites = context.app.favorites;
    final soldOut = product.stock <= 0;
    return Pressable(
      semanticLabel: product.title,
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ProductScreen(product: product))),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(AppRadii.lg),
          border: Border.all(color: p.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      // Sold-out goods stay visible but quieter, at the end of every list.
                      child: Opacity(
                        opacity: soldOut ? 0.55 : 1,
                        child: ProductImage(product: product),
                      ),
                    ),
                  ),
                  if (soldOut || product.isNew)
                    Positioned(
                      left: 12,
                      top: 12,
                      child: _Badge(
                        text: soldOut ? l.outOfStock : l.newBadge,
                        background: soldOut ? p.solid : p.accentFill,
                        foreground: soldOut ? p.textSecondary : p.onAccent,
                      ),
                    ),
                  Positioned(
                    right: 8,
                    top: 8,
                    child: ListenableBuilder(
                      listenable: favorites,
                      builder: (context, _) {
                        final on = favorites.contains(product.id);
                        return IconButton(
                          tooltip: on ? l.removeFromFavorites : l.addToFavorites,
                          style: IconButton.styleFrom(backgroundColor: p.glass, minimumSize: const Size(36, 36)),
                          onPressed: () => toggleFavorite(context, product.id),
                          icon: Icon(on ? Icons.favorite_rounded : Icons.favorite_border_rounded, size: 18, color: on ? p.danger : p.text),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PriceText(
                    product.price,
                    style: soldOut ? context.text.titleLarge?.copyWith(color: p.textTertiary, fontWeight: FontWeight.w800) : null,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    product.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.bodyMedium?.copyWith(color: p.textSecondary),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          shop.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.bodySmall?.copyWith(color: p.textTertiary),
                        ),
                      ),
                      if (shop.verified) ...[const SizedBox(width: 4), const VerifiedBadge()],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.text, required this.background, required this.foreground});

  final String text;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(AppRadii.xs)),
    child: Text(text, style: context.text.labelSmall?.copyWith(color: foreground, letterSpacing: 0.2)),
  );
}

/// Shop tile: logo, name, verified badge, rating and number of products.
class ShopCard extends StatelessWidget {
  const ShopCard({super.key, required this.shop, this.width});

  final Shop shop;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final count = shop.productCount ?? context.app.products.ofShop(shop.id).length;
    final place = shop.market.split(',').first.trim();
    return Pressable(
      semanticLabel: shop.name,
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ShopScreen(shop: shop))),
      child: SizedBox(
        width: width,
        child: SurfaceCard(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              ShopAvatar(shop),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(shop.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.titleSmall),
                        ),
                        if (shop.verified) ...[const SizedBox(width: 4), const VerifiedBadge()],
                      ],
                    ),
                    const SizedBox(height: 4),
                    RatingRow(rating: shop.rating, reviews: shop.reviews),
                    const SizedBox(height: 2),
                    Text(
                      [context.l10n.productsCount(count), if (place.isNotEmpty) place].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.bodySmall?.copyWith(color: p.textTertiary),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Two-column product grid that grows with screen width.
SliverGrid productGrid(List<Product> products) => SliverGrid(
  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
    maxCrossAxisExtent: 260,
    mainAxisSpacing: 12,
    crossAxisSpacing: 12,
    childAspectRatio: 0.62,
  ),
  delegate: SliverChildBuilderDelegate((context, i) => ProductCard(product: products[i]), childCount: products.length),
);

/// The same grid as placeholders while the first page loads.
SliverGrid productGridSkeleton({int count = 4}) => SliverGrid(
  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
    maxCrossAxisExtent: 260,
    mainAxisSpacing: 12,
    crossAxisSpacing: 12,
    childAspectRatio: 0.62,
  ),
  delegate: SliverChildBuilderDelegate((context, i) => const ProductSkeleton(), childCount: count),
);

class ProductSkeleton extends StatelessWidget {
  const ProductSkeleton({super.key});

  @override
  Widget build(BuildContext context) => SurfaceCard(
    padding: const EdgeInsets.all(4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: const [
        AspectRatio(aspectRatio: 1, child: Skeleton(radius: AppRadii.md)),
        Padding(
          padding: EdgeInsets.fromLTRB(8, 12, 8, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Skeleton(width: 80, height: 16),
              SizedBox(height: 8),
              Skeleton(height: 12),
              SizedBox(height: 6),
              Skeleton(width: 100, height: 12),
            ],
          ),
        ),
      ],
    ),
  );
}

/// The end of a long list: a spinner while the next page loads, or "try again" after an error.
class LoadMoreFooter extends StatelessWidget {
  const LoadMoreFooter({super.key, required this.loading, required this.failed, required this.onRetry});

  final bool loading;
  final bool failed;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const Padding(
        padding: EdgeInsets.all(AppSpace.lg),
        child: Center(child: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5))),
      );
    }
    if (failed) {
      return Center(
        child: TextButton.icon(onPressed: onRetry, icon: const Icon(Icons.refresh_rounded), label: Text(context.l10n.retry)),
      );
    }
    return const SizedBox.shrink();
  }
}
