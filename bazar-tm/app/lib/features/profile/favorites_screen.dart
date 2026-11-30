import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../core/theme/tokens.dart';
import '../../data/models.dart';
import '../../ui/api_errors.dart';
import '../../ui/cards.dart';
import '../../ui/common.dart';
import 'login_screen.dart';

/// Saved products. With a server they come from the account (any phone); a guest is invited to
/// sign in. Removing a heart here takes the product off the list at once.
class FavoritesScreen extends StatefulWidget {
  const FavoritesScreen({super.key});

  @override
  State<FavoritesScreen> createState() => _FavoritesScreenState();
}

class _FavoritesScreenState extends State<FavoritesScreen> {
  List<Product>? _items;
  Object? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  Future<void> _load() async {
    final app = context.app;
    if (app.favorites.needsSignIn) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final items = await app.catalog.savedProducts(app.favorites.ids);
      if (mounted) setState(() => _items = items);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final app = context.app;
    return PageScaffold(
      title: l.favorites,
      body: ListenableBuilder(
        listenable: Listenable.merge([app.favorites, app.auth]),
        builder: (context, _) {
          if (app.favorites.needsSignIn) {
            return EmptyState(
              icon: Icons.favorite_border_rounded,
              title: l.signInForFavorites,
              actionLabel: l.signIn,
              onAction: () async {
                await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const LoginScreen()));
                if (mounted) await _load();
              },
            );
          }
          if (_items == null && _error != null) {
            return EmptyState(
              icon: Icons.cloud_off_rounded,
              title: l.loadFailed,
              hint: errorText(l, _error!),
              actionLabel: l.retry,
              onAction: _load,
            );
          }
          if (_items == null || (_loading && _items!.isEmpty)) {
            return const Center(child: CircularProgressIndicator());
          }
          // A heart taken off here (or on a product page) removes the product from the list.
          final items = _items!.where((p) => app.favorites.contains(p.id)).toList();
          if (items.isEmpty) {
            return EmptyState(
              icon: Icons.favorite_border_rounded,
              title: l.favoritesEmpty,
              hint: l.favoritesEmptyHint,
              actionLabel: l.goToCatalog,
              onAction: () => context.openCatalog(),
            );
          }
          return RefreshIndicator(
            onRefresh: _load,
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverPadding(padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, 0), sliver: productGrid(items)),
                SliverToBoxAdapter(child: SizedBox(height: AppSpace.xxl + MediaQuery.paddingOf(context).bottom)),
              ],
            ),
          );
        },
      ),
    );
  }
}
